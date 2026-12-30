// SPDX-License-Identifier: MPL-2.0
// Player-scoped external subtitle registration registry for libmpv.
//
// Prevents stale `_registeredExternalSubKeys` from surviving `Player`
// recreation during kernel switches (`libmpvTexture` <-> `androidMpvHdr10` /
// `pcNativeHdrMpv`) or direct-link stream reopens, ensuring `sub-add` is never
// skipped on a fresh libmpv instance.

import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import 'player_dual_subtitle_helper.dart';
import 'player_subtitle_lifecycle.dart';

/// Tracks external subtitles registered via `sub-add` strictly scoped to a
/// single libmpv [Player] instance lifecycle (keyed by [boundPlayerId] and a
/// monotonic [bindingEpoch]).
class ExternalSubtitleRegistry {
  ExternalSubtitleRegistry({Object? initialPlayer, int? initialPlayerId}) {
    if (initialPlayer != null || initialPlayerId != null) {
      bindPlayer(initialPlayer, playerId: initialPlayerId);
    }
  }

  int? _boundPlayerId;
  int _bindingEpoch = 0;
  final Set<String> _registeredKeys = <String>{};

  int? get boundPlayerId => _boundPlayerId;
  int get bindingEpoch => _bindingEpoch;

  /// Read-only snapshot of normalized external subtitle keys currently
  /// registered on the bound libmpv instance.
  Set<String> get registeredKeys => Set<String>.unmodifiable(_registeredKeys);

  /// Canonical dedupe key for an external subtitle path or remote URI.
  static String normalizeKey(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty) return '';
    return isRemoteSubtitleUri(trimmed)
        ? trimmed.toLowerCase()
        : normalizeSubtitleLocalPath(trimmed).toLowerCase();
  }

  /// Resolves a stable instance identifier for a [Player] or fake player object.
  static int playerIdFor(Object player) => identityHashCode(player);

  bool isBoundTo(Object player, {int? playerId}) {
    final id = playerId ?? playerIdFor(player);
    return _boundPlayerId != null && _boundPlayerId == id;
  }

  /// Returns `true` ONLY when [rawUri] is registered on the active [playerId]
  /// (or the currently bound player when [playerId] is omitted).
  bool isRegistered(String rawUri, {int? playerId}) {
    if (playerId != null && playerId != _boundPlayerId) return false;
    final key = normalizeKey(rawUri);
    return key.isNotEmpty && _registeredKeys.contains(key);
  }

  /// Binds the registry to [player] / [playerId].
  ///
  /// When the player identity changes (or [forceReset] is `true`, e.g. during
  /// `_recreateLibmpvPlayerForKernelSwitch` where GC could reuse an address),
  /// clears all previously registered keys and increments [bindingEpoch].
  /// Returns `true` if a reset/rebind occurred.
  bool bindPlayer(Object? player, {int? playerId, bool forceReset = false}) {
    final nextId = playerId ?? (player != null ? playerIdFor(player) : null);
    if (!forceReset && nextId != null && nextId == _boundPlayerId) {
      return false;
    }
    _boundPlayerId = nextId;
    _bindingEpoch++;
    _registeredKeys.clear();
    return true;
  }

  /// Resets registered keys for a freshly created libmpv [Player].
  void resetForNewPlayer({Object? player, int? nextPlayerId}) {
    bindPlayer(player, playerId: nextPlayerId, forceReset: true);
  }

  /// Clears registered keys when the same libmpv [Player] reopens a new media
  /// stream (e.g. direct-link refresh, quality switch, or error retry), because
  /// `loadfile` drops previously `sub-add`ed tracks.
  void clearForMediaReopen() {
    _bindingEpoch++;
    _registeredKeys.clear();
  }

  /// Marks [rawUri] as registered on [player] / [playerId]. If the player
  /// changed, automatically resets stale entries from the previous player first.
  void markRegistered(String rawUri, {Object? player, int? playerId}) {
    if (player != null || playerId != null) {
      bindPlayer(player, playerId: playerId);
    }
    final key = normalizeKey(rawUri);
    if (key.isNotEmpty) {
      _registeredKeys.add(key);
    }
  }

  /// Removes [rawUri] from the active registration set (e.g. after deletion).
  void unregister(String rawUri) {
    final key = normalizeKey(rawUri);
    if (key.isNotEmpty) {
      _registeredKeys.remove(key);
    }
  }

  /// Ensures all [externalSubtitles] are registered on [player] via
  /// `sub-add <path> auto`, automatically resetting stale state if [player]
  /// has changed since the previous call.
  Future<int> syncExternalSubtitles({
    Player? player,
    Object? playerToken,
    int? playerId,
    required Iterable<FiraExternalSubtitle> externalSubtitles,
    Iterable<SubtitleTrack> existingTracks = const [],
    MpvCommandRunner? commandRunnerOverride,
  }) async {
    final token = playerToken ?? player;
    if (token != null || playerId != null) {
      bindPlayer(token, playerId: playerId);
    }
    return preRegisterExternalSubtitlesOnPlayer(
      player: player,
      externalSubtitles: externalSubtitles,
      registeredKeys: _registeredKeys,
      existingTracks: existingTracks,
      commandRunnerOverride: commandRunnerOverride,
    );
  }

  /// Rebinds the registry to a recreated/fresh libmpv [Player], re-registers
  /// all [externalSubtitles] (including ASS/SRT sidecars and downloaded subs),
  /// and restores an active dual-subtitle secondary track + pos/delay/override.
  Future<int> rebindAndResync({
    Player? player,
    Object? playerToken,
    int? playerId,
    required Iterable<FiraExternalSubtitle> externalSubtitles,
    Iterable<SubtitleTrack> existingTracks = const [],
    String? secondarySubtitleId,
    int? secondarySubPos,
    double? secondarySubDelaySec,
    FiraSecondarySubAssOverride? secondaryAssOverride,
    MpvCommandRunner? commandRunnerOverride,
    MpvPropertySetter? propertySetterOverride,
  }) async {
    final token = playerToken ?? player;
    bindPlayer(token, playerId: playerId, forceReset: true);
    final subsList = externalSubtitles.toList(growable: false);
    final added = await preRegisterExternalSubtitlesOnPlayer(
      player: player,
      externalSubtitles: subsList,
      registeredKeys: _registeredKeys,
      existingTracks: existingTracks,
      commandRunnerOverride: commandRunnerOverride,
    );

    final secId = secondarySubtitleId?.trim();
    if (secId != null && secId.isNotEmpty) {
      var effectiveSid = secId;
      final extMatch = subsList
          .where((e) => normalizeKey(e.uri) == normalizeKey(secId))
          .firstOrNull;
      if (extMatch != null) {
        final matched = findRegisteredSubtitleTrackMatch(
          SubtitleTrack.uri(
            extMatch.uri,
            title: extMatch.title,
            language: extMatch.language,
          ),
          existingTracks,
        );
        if (matched != null) {
          effectiveSid = matched.id;
        }
      }
      await DualSubtitleMpvControls.setSecondaryTrack(
        player,
        effectiveSid,
        propertySetterOverride: propertySetterOverride,
      );
      if (secondarySubPos != null) {
        await DualSubtitleMpvControls.setSecondaryPosition(
          player,
          secondarySubPos,
          propertySetterOverride: propertySetterOverride,
        );
      }
      if (secondarySubDelaySec != null && secondarySubDelaySec.abs() > 0.001) {
        await DualSubtitleMpvControls.setSecondaryDelay(
          player,
          secondarySubDelaySec,
          propertySetterOverride: propertySetterOverride,
        );
      }
      if (secondaryAssOverride != null &&
          secondaryAssOverride != FiraSecondarySubAssOverride.no) {
        await DualSubtitleMpvControls.setSecondaryAssOverride(
          player,
          secondaryAssOverride,
          propertySetterOverride: propertySetterOverride,
        );
      }
    }
    return added;
  }
}
