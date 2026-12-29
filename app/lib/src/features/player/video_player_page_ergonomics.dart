// Phase 2 Player Subtitle & Playback Ergonomics coordinator:
// - Dual-subtitle external track pre-registration (`sub-add <path> auto`) +
//   secondary subtitle position (`secondary-sub-pos`) & delay (`secondary-sub-delay`)
// - In-player NAS/remote subtitle browser & downloaded subtitle deletion
// - Mobile cellular (non-WiFi) streaming data guard (once per session)
// - Runtime libmpv HW -> SW decode fallback watcher + concise toast

part of 'video_player_page.dart';

extension _VideoPlayerErgonomics on _VideoPlayerPageState {
  void _onOsdChromeHoverChanged(bool hovered) {
    final effective = hovered && _osdVisibleVN.value && !_locked;
    _pointerOverOsd = effective;
    _v042.pointerOverOsdVN.value = effective;
    if (effective) {
      _hideTimer?.cancel();
    } else {
      _scheduleHideOsd();
    }
  }

  void _revealLockHint() {
    _lockHintTimer?.cancel();
    _update(() => _showLockHint = true);
    _lockHintTimer = Timer(FiraDurations.osdAutoHide, () {
      if (mounted) _update(() => _showLockHint = false);
    });
  }

  void _toggleScreenLock() {
    unawaited(HapticFeedback.lightImpact());
    final nextLocked = !_locked;
    if (nextLocked) {
      _osdVisibleVN.value = false;
      _scrubPreviewPosVN.value = null;
    } else {
      _osdVisibleVN.value = true;
    }
    _update(() {
      _locked = nextLocked;
      if (nextLocked) {
        _dragMode = FiraDragGestureMode.none;
      } else {
        _showLockHint = false;
      }
    });
    if (nextLocked) {
      _revealLockHint();
    } else {
      _scheduleHideOsd();
    }
  }

  Future<void> _toggleFullscreen() async {
    if (!_fullscreen.isSupported) {
      _handleDoubleTapPlayPause();
      return;
    }
    final next = await _fullscreen.toggleFullScreen();
    if (!mounted) return;
    _update(() {});
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    _showTransient(buildFullscreenFeedback(next, zh: zh));
  }

  Set<String> get _deletableDownloadedSubtitleUris => {
    for (final s in _downloadedSubs) s.uri.trim().toLowerCase(),
  };

  /// Checks whether mobile cellular streaming data guard should pause & prompt
  /// before opening/playing a non-local remote stream.
  ///
  /// Returns `true` when playback is allowed to proceed, or `false` when the
  /// user chose Exit (or the page was disposed).
  Future<bool> _ensureCellularStreamingAllowed() async {
    if (_teardown.isDisposed || !mounted) return false;
    final shouldPrompt = await _cellularGuard.shouldPromptForTarget(
      core: _core,
      target: widget.target,
    );
    if (!shouldPrompt) return true;
    if (_teardown.isDisposed || !mounted) return false;

    unawaited(_backendPause());
    final decision = await showPlayerCellularGuardDialog(context);
    if (_teardown.isDisposed || !mounted) return false;

    switch (decision) {
      case CellularGuardDecision.continuePlayback:
        _cellularGuard.markConfirmedForSession();
        return true;
      case CellularGuardDecision.dontAskAgain:
        await _cellularGuard.disableFutureWarnings(_core);
        return true;
      case CellularGuardDecision.exitPlayer:
        await _exitPlayer();
        return false;
    }
  }

  void _markExternalSubtitleRegistered(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty) return;
    final key = isRemoteSubtitleUri(trimmed)
        ? trimmed.toLowerCase()
        : normalizeSubtitleLocalPath(trimmed).toLowerCase();
    _registeredExternalSubKeys.add(key);
  }

  /// Pre-registers all discovered external & downloaded subtitles with libmpv
  /// (`sub-add <path> auto`) so embedded+external and external+external pairs
  /// appear as selectable `secondary-sid` tracks without duplicate entries.
  Future<void> _preRegisterExternalSubtitlesOnMpv() async {
    if (_teardown.isDisposed || _isMedia3Active) return;
    final subs = _mergedExternalSubtitles;
    if (subs.isEmpty) return;
    await preRegisterExternalSubtitlesOnPlayer(
      player: _player,
      externalSubtitles: subs,
      registeredKeys: _registeredExternalSubKeys,
      existingTracks: _tracks.subtitle,
    );
  }

  /// Selects or clears the secondary subtitle track (`secondary-sid`) with
  /// Media3 guard and automatic `sub-add` pre-registration for external tracks.
  Future<void> _onSecondarySubChanged(String? id) async {
    if (_teardown.isDisposed || _isMedia3Active) return;
    final trimmed = id?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      _update(() => _secondarySubId = null);
      await DualSubtitleMpvControls.setSecondaryTrack(_player, null);
      return;
    }

    var effectiveSid = trimmed;
    final isKnownMpvTrack = _tracks.subtitle.any((t) => t.id == trimmed);
    if (!isKnownMpvTrack) {
      // External subtitle URI selected before mpv emitted its numeric sid:
      // pre-register via `sub-add <path> auto` and try matching by title/id.
      final ext = _mergedExternalSubtitles
          .where((e) => e.uri.trim() == trimmed)
          .firstOrNull;
      if (ext != null) {
        await preRegisterExternalSubtitlesOnPlayer(
          player: _player,
          externalSubtitles: [ext],
          registeredKeys: _registeredExternalSubKeys,
          existingTracks: _tracks.subtitle,
        );
        final matched = findRegisteredSubtitleTrackMatch(
          SubtitleTrack.uri(
            ext.uri,
            title: ext.title,
            language: ext.language,
          ),
          _tracks.subtitle,
        );
        if (matched != null) {
          effectiveSid = matched.id;
        }
      }
    }

    _update(() => _secondarySubId = effectiveSid);
    await DualSubtitleMpvControls.setSecondaryTrack(_player, effectiveSid);
    await DualSubtitleMpvControls.setSecondaryPosition(
      _player,
      _secondarySubPos,
    );
    if (_secondarySubDelaySec != 0.0) {
      await DualSubtitleMpvControls.setSecondaryDelay(
        _player,
        _secondarySubDelaySec,
      );
    }
  }

  /// Adjusts `secondary-sub-pos` (`0..100`) when libmpv secondary track is active.
  void _onSecondarySubPosChanged(int pos) {
    if (_teardown.isDisposed ||
        _isMedia3Active ||
        _secondarySubId == null ||
        _secondarySubId!.isEmpty) {
      return;
    }
    final clamped = pos.clamp(
      DualSubtitleMpvControls.minSecondaryPos,
      DualSubtitleMpvControls.maxSecondaryPos,
    );
    _update(() => _secondarySubPos = clamped);
    unawaited(DualSubtitleMpvControls.setSecondaryPosition(_player, clamped));
  }

  /// Adjusts `secondary-sub-delay` (`-5.0..+5.0s`) when libmpv secondary track is active.
  void _onSecondarySubDelayChanged(double sec) {
    if (_teardown.isDisposed ||
        _isMedia3Active ||
        _secondarySubId == null ||
        _secondarySubId!.isEmpty) {
      return;
    }
    final clamped = sec.clamp(
      DualSubtitleMpvControls.minSecondaryDelaySec,
      DualSubtitleMpvControls.maxSecondaryDelaySec,
    );
    _update(() => _secondarySubDelaySec = clamped);
    unawaited(DualSubtitleMpvControls.setSecondaryDelay(_player, clamped));
  }

  /// Opens the in-player NAS / remote source subtitle browser and mounts the picked track.
  void _openRemoteSubtitleBrowser() {
    _openModalWithOsdHold(
      showPlayerRemoteSubtitleBrowser(context, core: _core).then((picked) async {
        if (picked == null || !mounted || _teardown.isDisposed) return;
        final ext = FiraExternalSubtitle(
          uri: picked.id,
          title: picked.title ?? picked.id.split(RegExp(r'[/\\]')).last,
          language: picked.language,
          format: picked.id.split('?').first.split('.').last.toLowerCase(),
        );
        _update(() {
          _sidecarSubs = [
            ext,
            for (final existing in _sidecarSubs)
              if (existing.uri.toLowerCase() != ext.uri.toLowerCase()) existing,
          ];
        });
        await _selectSubtitleTrack(picked);
        unawaited(_preRegisterExternalSubtitlesOnMpv());
      }),
    );
  }

  /// Deletes a cached/downloaded subtitle item from [DownloadedSubtitleStore]
  /// and disk, clearing active primary/secondary selection if it was in use.
  Future<void> _deleteDownloadedSubtitle(FiraExternalSubtitle sub) async {
    if (_teardown.isDisposed) return;
    await DownloadedSubtitleStore.deleteDownloaded(
      _core,
      itemId: widget.target.itemId,
      itemUid: widget.target.itemUid,
      path: sub.uri,
    );
    final normKey = isRemoteSubtitleUri(sub.uri)
        ? sub.uri.trim().toLowerCase()
        : normalizeSubtitleLocalPath(sub.uri).toLowerCase();
    _registeredExternalSubKeys.remove(normKey);

    final wasPrimary =
        _activeTrack.subtitle.id.trim().toLowerCase() == normKey ||
        _activeTrack.subtitle.id.trim().toLowerCase() ==
            sub.uri.trim().toLowerCase();
    final wasSecondary =
        (_secondarySubId ?? '').trim().toLowerCase() == normKey ||
        (_secondarySubId ?? '').trim().toLowerCase() ==
            sub.uri.trim().toLowerCase();

    _update(() {
      _downloadedSubs = _downloadedSubs
          .where((e) => e.uri.trim().toLowerCase() != sub.uri.trim().toLowerCase())
          .toList();
      if (wasSecondary) {
        _secondarySubId = null;
      }
    });

    if (wasSecondary && !_isMedia3Active) {
      unawaited(DualSubtitleMpvControls.setSecondaryTrack(_player, null));
    }
    if (wasPrimary) {
      await _selectSubtitleTrack(SubtitleTrack.no());
    }
  }

  /// Attaches a real-time libmpv `hwdec-current` observer to detect unexpected
  /// runtime HW -> SW decode fallbacks during playback.
  Future<void> _attachHwdecCurrentObserver() async {
    final prev = _unobserveHwdecCurrent;
    if (prev != null) await prev();
    if (_teardown.isDisposed || !mounted || _isMedia3Active) return;
    _unobserveHwdecCurrent = await HwdecFallbackWatcher.observeHwdecCurrent(
      _player,
      (raw) => _handleHwdecObservation(raw, videoReady: (_videoWidth ?? 0) > 0),
    );
  }

  void _handleHwdecObservation(String? rawValue, {bool videoReady = false}) {
    if (_teardown.isDisposed || !mounted || _isMedia3Active) return;
    final event = _hwdecWatcher.recordHwdecValue(
      rawValue,
      videoReady: videoReady,
    );
    if (event == null) return;
    unawaited(
      AppDiagnosticLog.instance.warn(
        'Player',
        'Runtime libmpv HW->SW decode fallback (${event.previousDecoder ?? 'hw'} -> no)',
      ),
    );
    _showTransient(
      HwdecFallbackWatcher.buildFallbackToast(
        event,
        Localizations.localeOf(context),
      ),
      duration: const Duration(milliseconds: 2800),
    );
  }
}
