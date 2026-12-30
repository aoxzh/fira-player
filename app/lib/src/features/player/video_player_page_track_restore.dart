// SPDX-License-Identifier: MPL-2.0
// External subtitle merging, confirmed backend audio/subtitle track selection
// (Review #2), and generation-guarded track preference persistence/restore
// delegating to [PlaybackTrackController] & [ExternalSubtitleRegistry].

part of 'video_player_page.dart';

extension _VideoPlayerTrackRestore on _VideoPlayerPageState {
  List<FiraExternalSubtitle> get _mergedExternalSubtitles {
    final seen = <String>{};
    final out = <FiraExternalSubtitle>[];
    for (final s in [
      ..._downloadedSubs,
      ..._sidecarSubs,
      ...widget.target.externalSubtitles,
    ]) {
      final k = s.uri.trim().toLowerCase();
      if (k.isNotEmpty && seen.add(k)) out.add(s);
    }
    return out;
  }

  Future<bool> _restoreTrackPreferences(
    Tracks tracks, {
    int? sessionGen,
  }) async {
    final gen = sessionGen ?? _sessionController.generation;
    final capturedPlayer = _player;
    bool isStale() =>
        _teardown.isDisposed ||
        !mounted ||
        _isMedia3Active ||
        _switchingKernel ||
        _switchingEpisode ||
        !_sessionController.isCurrentGeneration(gen) ||
        !identical(capturedPlayer, _player);

    if (isStale()) return true;
    try {
      final appLocale = mounted
          ? Localizations.maybeLocaleOf(context)?.toLanguageTag()
          : null;
      final memKey = resolveTrackMemoryKey(
        target: widget.target,
        queue: widget.queue,
      );
      final subtitleStyle =
          await ref.read(subtitleStyleConfigProvider.notifier).ensureLoaded();
      if (isStale()) return true;
      if (_downloadedSubs.isEmpty && _sidecarSubs.isEmpty) {
        final discovered = await DownloadedSubtitleStore.discoverAllForTarget(
          core: _core,
          target: widget.target,
        );
        if (isStale()) return true;
        _downloadedSubs = discovered.downloaded;
        _sidecarSubs = discovered.sidecarsAndTarget;
      }
      if (_userChangedAudioTrack && _userChangedSubtitleTrack) {
        unawaited(_preRegisterExternalSubtitlesOnMpv());
        return true;
      }
      final effectiveTracks = Tracks(
        video: tracks.video,
        audio: _userChangedAudioTrack ? const [] : tracks.audio,
        subtitle: _userChangedSubtitleTrack ? const [] : tracks.subtitle,
      );
      final delays = await restorePlayerTrackPref(
        core: _core,
        player: capturedPlayer,
        itemUid: widget.target.itemUid,
        seriesOrItemKey: memKey,
        tracks: effectiveTracks,
        initialAudioIndex:
            _userChangedAudioTrack ? null : widget.initialAudioIndex,
        initialSubtitleIndex:
            _userChangedSubtitleTrack ? null : widget.initialSubtitleIndex,
        engineSettings: ref.read(playerEngineSettingsProvider),
        appLocale: appLocale,
        downloadedSubtitles:
            _userChangedSubtitleTrack ? const [] : _downloadedSubs,
        sidecarsAndTargetSubtitles:
            _userChangedSubtitleTrack ? const [] : _sidecarSubs,
        subtitleStyle: subtitleStyle,
        pgsDecoderAvailable: _v042.pgsDecoderSupported,
        onPgsUnsupported: (sub) {
          if (!isStale()) unawaited(_evaluateSubtitleRenderDecision(sub));
        },
        onSubtitleApplied: (applied) {
          if (!isStale() && !_userChangedSubtitleTrack) {
            if (applied.uri) _markExternalSubtitleRegistered(applied.id);
            _update(() => _activeTrack = _activeTrack.copyWith(subtitle: applied));
          }
        },
      );
      if (isStale()) return true;
      if (delays != null && (delays.$1 != 0 || delays.$2 != 0)) {
        _update(() {
          _audioDelaySec = delays.$1;
          _subDelaySec = delays.$2;
        });
      }
      unawaited(_preRegisterExternalSubtitlesOnMpv());
      return true;
    } catch (_) {
      return isStale();
    }
  }

  void _saveTrackPreferences() {
    if (_teardown.isDisposed || isIsolatedNsfwItemUid(widget.target.itemUid)) {
      return;
    }
    persistPlayerTrackPref(
      core: _core,
      itemUid: widget.target.itemUid,
      seriesOrItemKey: resolveTrackMemoryKey(
        target: widget.target,
        queue: widget.queue,
      ),
      activeTrack: _activeTrack,
      audioDelaySec: _audioDelaySec,
      subDelaySec: _subDelaySec,
    );
  }

  /// Selects an audio track through [PlaybackTrackController] and ONLY updates
  /// `_activeTrack` and persists preference when the backend confirms
  /// `TrackSelectionResult.isSelected == true` (Review #2).
  Future<TrackSelectionResult> _selectAudioTrack(
    AudioTrack track, {
    bool persistPref = true,
  }) async {
    final gen = _sessionController.generation;
    final backend = _backendCoordinator.activeBackend;
    if (_teardown.isDisposed || backend == null) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'No active backend',
        generation: gen,
      );
    }
    final identity =
        _androidMedia3?.identityForTrackId(track.id) ??
        StableTrackIdentity.fromAudioTrack(track);
    return _trackController.selectAudioTrack(
      track: track,
      backend: backend,
      sessionGeneration: gen,
      readActiveTrack: () => _activeTrack,
      commitActiveTrack: (next) => _update(() => _activeTrack = next),
      onPersistPreference: persistPref ? _saveTrackPreferences : null,
      onSelectionFailed: _reportTrackSelectionFailure,
      userInitiated: persistPref,
      identity: identity,
    );
  }

  void _reportTrackSelectionFailure(TrackSelectionResult result) {
    if (!mounted || _teardown.isDisposed) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final label = switch (result.status) {
      TrackSelectionStatus.trackNotFound =>
        zh ? '未找到目标轨道，已保持原轨道' : 'Track not found — kept previous track',
      TrackSelectionStatus.unsupported =>
        zh ? '当前内核不支持该轨道' : 'Track unsupported on active backend',
      TrackSelectionStatus.backendRejected =>
        zh ? '轨道切换失败，已保持原轨道' : 'Track switch rejected by backend',
      TrackSelectionStatus.selected => '',
    };
    if (label.isEmpty) return;
    _showTransient(
      FiraTransientFeedback(
        icon: Icons.error_outline_rounded,
        label: label,
        accentColor: FiraPalette.darkFlameGold,
      ),
    );
  }

  /// Selects a subtitle track and ONLY commits `_activeTrack` + persists user
  /// preferences when the backend confirms `TrackSelectionResult.isSelected` (Review #2).
  Future<TrackSelectionResult> _selectSubtitleTrack(
    SubtitleTrack track, {
    bool persistPref = true,
  }) async {
    final gen = _sessionController.generation;
    if (_teardown.isDisposed) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Player disposed',
        generation: gen,
      );
    }
    if (_isMedia3Active) {
      final identity =
          _androidMedia3?.identityForTrackId(track.id) ??
          StableTrackIdentity.fromSubtitleTrack(
            track,
            externalUriOverride:
                _androidMedia3?.externalSubtitleUriForTrack(track),
          );
      final result = await _backendSelectSubtitleTrack(
        track,
        identity: identity,
      );
      if (result.triggeredKernelSwitch ||
          !mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        return result;
      }
      if (result.isSelected) {
        if (persistPref) _trackController.markUserSubtitleChanged();
        _update(() => _activeTrack = _activeTrack.copyWith(subtitle: track));
        if (persistPref) _saveTrackPreferences();
      } else {
        unawaited(
          AppDiagnosticLog.instance.warn(
            'Subtitle',
            'Media3 subtitle selection rejected (${result.status.wireValue}, id=${track.id}): ${result.reason ?? 'unknown'}',
          ),
        );
        _reportTrackSelectionFailure(result);
      }
      return result;
    }
    try {
      final decision = await _evaluateSubtitleRenderDecision(track);
      if (_teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        return TrackSelectionResult.backendRejected(
          trackId: track.id,
          requestedTrackId: track.id,
          reason: 'Session superseded',
          generation: gen,
        );
      }
      if (decision.pgsUnsupportedWarning) {
        if (mounted && !_teardown.isDisposed) {
          _update(
            () => _activeTrack = _activeTrack.copyWith(subtitle: SubtitleTrack.no()),
          );
        }
        return TrackSelectionResult.unsupported(
          trackId: track.id,
          requestedTrackId: track.id,
          reason: 'PGS bitmap subtitle unsupported on current libmpv build',
          generation: gen,
        );
      }
      final mountedTrack = await mountSubtitleTrackOnPlayer(
        player: _player,
        track: track,
        subtitleStyle: ref.read(subtitleStyleConfigProvider),
        core: _core,
        existingTracks: _tracks.subtitle,
        renderDecision: decision,
      );
      if (!_sessionController.isCurrentGeneration(gen) || _teardown.isDisposed) {
        return TrackSelectionResult.backendRejected(
          trackId: track.id,
          requestedTrackId: track.id,
          reason: 'Session superseded after mount',
          generation: gen,
        );
      }
      if (track.uri) _markExternalSubtitleRegistered(track.id);
      if (mountedTrack.uri) _markExternalSubtitleRegistered(mountedTrack.id);
      if (!mounted || _teardown.isDisposed) {
        return TrackSelectionResult.backendRejected(
          trackId: track.id,
          requestedTrackId: track.id,
          reason: 'Widget unmounted',
          generation: gen,
        );
      }
      if (persistPref) _trackController.markUserSubtitleChanged();
      _update(() => _activeTrack = _activeTrack.copyWith(subtitle: mountedTrack));
      if (persistPref) _saveTrackPreferences();
      return TrackSelectionResult.selected(
        trackId: mountedTrack.id,
        requestedTrackId: track.id,
        generation: gen,
      );
    } catch (e) {
      unawaited(
        AppDiagnosticLog.instance.error('Subtitle', 'Failed to mount subtitle', e),
      );
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.toString(),
        generation: gen,
      );
    }
  }

  Future<void> _mountDownloadedOnlineSubtitle(
    SubtitleTrack track,
    String? savedPath,
    FiraOnlineSubtitleResult source,
    FiraOnlineSubtitleDownload download,
  ) async {
    final gen = _sessionController.generation;
    final style = ref.read(subtitleStyleConfigProvider);
    final resolvedPath = track.uri ? track.id : (savedPath ?? '');
    if (resolvedPath.isNotEmpty) {
      final rec = FiraDownloadedSubtitleRecord(
        path: resolvedPath,
        title: track.title ?? download.fileName,
        language: track.language ?? source.language,
        format: download.format,
        provider: download.provider,
        downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (!isIsolatedNsfwItemUid(widget.target.itemUid)) {
        await DownloadedSubtitleStore.recordDownloaded(
          _core,
          itemId: widget.target.itemId,
          itemUid: widget.target.itemUid,
          record: rec,
        );
      }
      if (!_sessionController.isCurrentGeneration(gen) || _teardown.isDisposed) {
        return;
      }
      final extSub = rec.toExternalSubtitle();
      _downloadedSubs = [
        extSub,
        for (final existing in _downloadedSubs)
          if (existing.uri.toLowerCase() != extSub.uri.toLowerCase()) existing,
      ];
    }

    SubtitleTrack mountedTrack;
    if (_isMedia3Active) {
      final result = await _backendSelectSubtitleTrack(track);
      mountedTrack = track;
      if (!mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      if (!result.triggeredKernelSwitch) {
        if (!result.isSelected) {
          _reportTrackSelectionFailure(result);
          return;
        }
        _update(() => _activeTrack = _activeTrack.copyWith(subtitle: mountedTrack));
        _saveTrackPreferences();
      }
    } else {
      final decision = await _evaluateSubtitleRenderDecision(track);
      if (_teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      mountedTrack = await mountSubtitleTrackOnPlayer(
        player: _player,
        track: track,
        subtitleStyle: style,
        core: _core,
        existingTracks: _tracks.subtitle,
        renderDecision: decision,
      );
      if (decision.pgsUnsupportedWarning) {
        if (mounted && !_teardown.isDisposed) {
          _update(
            () => _activeTrack = _activeTrack.copyWith(subtitle: SubtitleTrack.no()),
          );
        }
        return;
      }
      if (track.uri) _markExternalSubtitleRegistered(track.id);
      if (mountedTrack.uri) _markExternalSubtitleRegistered(mountedTrack.id);
      unawaited(_preRegisterExternalSubtitlesOnMpv());
      if (!mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      _update(() => _activeTrack = _activeTrack.copyWith(subtitle: mountedTrack));
      _saveTrackPreferences();
    }
    final l10n = AppLocalizations.of(context);
    final destLabel = formatSubtitleSaveDestinationLabel(
      Localizations.localeOf(context),
      savedToSidecar: download.savedToSidecar,
      registeredInDb: download.registeredInDb,
    );
    _showTransient(FiraTransientFeedback(
      icon: Icons.subtitles_rounded,
      label: l10n.playerOnlineSubtitleLoaded,
      subtitle: destLabel,
      accentColor: FiraPalette.darkCinemaCyan,
    ));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          mountedTrack.title != null && mountedTrack.title!.isNotEmpty
              ? '${l10n.playerOnlineSubtitleLoaded}: ${mountedTrack.title} · $destLabel'
              : '${l10n.playerOnlineSubtitleLoaded} · $destLabel',
        ),
      ),
    );
  }
}
