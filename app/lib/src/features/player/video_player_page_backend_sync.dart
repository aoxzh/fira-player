// Playback backend state preservation, unified user-seek synchronization,
// chapter/intro-segment loading, and optical disc menu exit helpers.
// Extracted from video_player_page_native_backend.dart to keep every file well <= 1000 lines.

part of 'video_player_page.dart';

/// Pure structural equality for [FiraSkipSegment] lists so repeated duration
/// ticks on HLS / live / progressive streams never cause spurious full-page rebuilds.
bool areSkipSegmentsEqual(
  List<FiraSkipSegment> a,
  List<FiraSkipSegment> b,
) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final x = a[i];
    final y = b[i];
    if (x.kind != y.kind ||
        x.start != y.start ||
        x.end != y.end ||
        x.title != y.title) {
      return false;
    }
  }
  return true;
}

/// Resolves whether a user Play/Pause toggle transitions to playing (`true`)
/// or pausing (`false`), strictly matching `_backendPlayOrPause` when buffering.
bool resolvePlayStateAfterToggle({
  required bool isPlaying,
  required bool isBuffering,
  required bool desiredPlaying,
}) => !(isPlaying || (isBuffering && desiredPlaying));

extension _VideoPlayerBackendSync on _VideoPlayerPageState {
  LiveThumbnailPreviewController _buildLiveThumbController(String uri) {
    final platform = _player.platform;
    return LiveThumbnailPreviewController(
      uri: uri,
      httpHeaders: widget.httpHeaders,
      libmpvPath: platform is NativePlayer ? platform.nativeLibraryPath : null,
    );
  }

  TrickplayFrameLoader? _resolvePrimaryTrickplayLoader() {
    if (widget.onRequestTrickplayFrame != null) {
      return widget.onRequestTrickplayFrame;
    }
    if (widget.target.itemId > 0) {
      return createLiveTrickplayLoader(
        core: _core,
        itemId: widget.target.itemId,
      );
    }
    final directRef = _directMediaRef;
    if (directRef != null) {
      return createDirectTrickplayLoader(
        core: _core,
        sourceId: directRef.sourceId,
        remoteId: directRef.remoteId,
      );
    }
    return null;
  }

  Future<TrickplayPreviewFrame?> _requestTrickplayFrame(Duration position) {
    if (_teardown.isDisposed) return Future<TrickplayPreviewFrame?>.value(null);
    return _liveThumbController.composeWithPrimary(_primaryTrickplayLoader)(
      position,
    );
  }

  void _swapLiveThumbControllerForUri(String nextUri) {
    if (_teardown.isDisposed) return;
    final clean = nextUri.trim();
    if (clean.isEmpty || clean == _liveThumbController.uri) return;
    final previous = _liveThumbController;
    _liveThumbController = _buildLiveThumbController(clean);
    unawaited(previous.dispose());
  }

  void _maybeTriggerAutoCleanWatched(Duration pos) {
    if (_autoCleanWatchedTriggered ||
        _teardown.isDisposed ||
        isIsolatedNsfwItemUid(widget.target.itemUid)) {
      return;
    }
    final durMs = _durationVN.value.inMilliseconds > 0
        ? _durationVN.value.inMilliseconds
        : widget.target.durationMs;
    if (!hasCrossedWatchedThreshold(
      positionMs: pos.inMilliseconds,
      durationMs: durMs,
    )) {
      return;
    }
    _autoCleanWatchedTriggered = true;
    unawaited(_persistWatchedAndAutoClean(posMs: pos.inMilliseconds, durMs: durMs));
  }

  Future<void> _persistAndAutoCleanOnCompletion() async {
    if (_teardown.isDisposed || isIsolatedNsfwItemUid(widget.target.itemUid)) {
      return;
    }
    final durMs = _durationVN.value.inMilliseconds > 0
        ? _durationVN.value.inMilliseconds
        : widget.target.durationMs;
    final posMs = durMs > 0 ? durMs : _positionVN.value.inMilliseconds;
    _autoCleanWatchedTriggered = true;
    await _persistWatchedAndAutoClean(posMs: posMs, durMs: durMs);
  }

  Future<void> _persistWatchedAndAutoClean({
    required int posMs,
    required int durMs,
  }) async {
    try {
      await reportPlaybackProgressToCore(
        core: _core,
        target: widget.target,
        positionMs: posMs,
        durationMs: durMs,
        isPaused: !_playing,
        isStopped: false,
      );
    } catch (_) {}
    await triggerAutoCleanWatchedIfEnabled(_core);
  }

  void _maybeAutoCleanAfterProgressPersisted({
    required int posMs,
    required int durMs,
  }) {
    if (_autoCleanWatchedTriggered ||
        !hasCrossedWatchedThreshold(positionMs: posMs, durationMs: durMs)) {
      return;
    }
    _autoCleanWatchedTriggered = true;
    unawaited(triggerAutoCleanWatchedIfEnabled(_core));
  }

  /// Toggles playback and broadcasts the matching Play/Pause state to SyncPlay
  /// peers, returning `true` when transitioning to playing.
  bool _togglePlayPauseWithSyncPlay() {
    final willPlay = resolvePlayStateAfterToggle(
      isPlaying: _playing,
      isBuffering: _bufferingVN.value,
      desiredPlaying: _desiredPlaying,
    );
    unawaited(_backendPlayOrPause());
    if (willPlay) {
      _syncPlay.sendPlay(_positionVN.value);
    } else {
      _syncPlay.sendPause(_positionVN.value);
    }
    return willPlay;
  }

  /// Commits a user-initiated seek to [targetPos], keeping active playback
  /// backend, SyncPlay room peers, and OS MediaSession / SMTC in sync.
  void _commitUserSeek(Duration targetPos, {bool rescheduleOsd = false}) {
    if (_teardown.isDisposed) return;
    final dur = _durationVN.value;
    final clamped = targetPos.isNegative
        ? Duration.zero
        : (dur > Duration.zero && targetPos > dur ? dur : targetPos);
    unawaited(_backendSeek(clamped));
    _syncPlay.sendSeek(clamped, playing: _playing);
    _syncPlatformMediaSession(force: true, overridePosition: clamped);
    if (rescheduleOsd) _scheduleHideOsd();
  }

  void _syncSkipSegmentsIfChanged([Duration? durationOverride]) {
    final nextSegs = _computeSkipSegments(durationOverride);
    if (areSkipSegmentsEqual(_skipSegments, nextSegs)) return;
    if (mounted && !_teardown.isDisposed) {
      _update(() => _skipSegments = nextSegs);
    } else {
      _skipSegments = nextSegs;
    }
  }

  /// Re-applies live user playback state (speed, volume, A/V delays, audio
  /// enhancement, shaders, dual-subtitle controls, hwdec watcher, external sub
  /// pre-registration) onto `libmpv` after initial open or a live kernel switch
  /// from Android Media3 back to `libmpvTexture`.
  Future<void> _reapplyLibmpvPlaybackStateAfterOpen(
    PlayerEngineSettings engineSettings, {
    bool restoreDelaysAndVolume = false,
  }) async {
    if (_teardown.isDisposed || !mounted || _isMedia3Active) return;
    if ((_speed - 1.0).abs() > 0.01) {
      unawaited(_player.setRate(_speed));
    }
    if (restoreDelaysAndVolume) {
      if (!_usesAndroidHardwareVolume && (_volume - 100.0).abs() > 0.5) {
        unawaited(_player.setVolume(_volume));
      }
      if (_audioDelaySec.abs() > 0.001 || _subDelaySec.abs() > 0.001) {
        unawaited(
          MpvEngineConfigurator.setDelays(
            _player,
            audioDelaySec: _audioDelaySec.abs() > 0.001 ? _audioDelaySec : null,
            subDelaySec: _subDelaySec.abs() > 0.001 ? _subDelaySec : null,
          ),
        );
      }
    }
    if (_shaderPreset != FiraShaderPreset.off ||
        _hasActiveCustomShaderChainV042 ||
        (_customShaderPath?.isNotEmpty ?? false)) {
      unawaited(_applyShaderPreset(customPath: _customShaderPath));
    }
    if (_audioEnhance.hasFilters ||
        _audioEnhance.clampedGain > 100.5 ||
        !engineSettings.audioEq.isFlat) {
      unawaited(
        MpvProControls.applyAudioEnhance(
          _player,
          _audioEnhance,
          includeLoudnorm: engineSettings.audioLoudnorm,
          channelMode: engineSettings.audioChannelMode,
          audioPitchCorrection: engineSettings.audioPitchCorrection,
          passthroughMode: engineSettings.effectiveAudioPassthroughMode,
          audioEq: engineSettings.audioEq,
        ),
      );
    }
    if (_secondarySubId != null && _secondarySubId!.isNotEmpty) {
      unawaited(
        DualSubtitleMpvControls.setSecondaryTrack(_player, _secondarySubId),
      );
      unawaited(
        DualSubtitleMpvControls.setSecondaryPosition(_player, _secondarySubPos),
      );
      if (_secondarySubDelaySec.abs() > 0.001) {
        unawaited(
          DualSubtitleMpvControls.setSecondaryDelay(
            _player,
            _secondarySubDelaySec,
          ),
        );
      }
      if (_v042.secondarySubAssOverride != FiraSecondarySubAssOverride.no) {
        unawaited(
          DualSubtitleMpvControls.setSecondaryAssOverride(
            _player,
            _v042.secondarySubAssOverride,
          ),
        );
      }
    }
    unawaited(_attachHwdecCurrentObserver());
    unawaited(_preRegisterExternalSubtitlesOnMpv());
  }

  List<FiraSkipSegment> _computeSkipSegments([Duration? durationOverride]) {
    final dur = durationOverride ??
        (_durationVN.value > Duration.zero
            ? _durationVN.value
            : Duration(milliseconds: widget.target.durationMs));
    final base = mergeIntroSegments(
      persisted: _persistedIntros,
      chapters: _chapters,
      totalDuration: dur,
    );
    return synthesizeSeriesSkipSegments(
      pref: _seriesSkipPref,
      totalDuration: dur,
      existing: base,
    );
  }

  Future<void> _loadSeriesSkipPreferences() async {
    final seriesKey = resolveSeriesSkipKey(
      target: widget.target,
      queue: widget.queue,
    );
    if (seriesKey == null || _teardown.isDisposed) return;
    final pref = await SeriesSkipPreference.load(_core, seriesKey);
    if (!mounted || _teardown.isDisposed) return;
    _update(() {
      _seriesSkipPref = pref;
      _skipSegments = _computeSkipSegments();
    });
  }

  Future<void> _loadPersistedIntros() async {
    if (widget.target.itemId <= 0 || _teardown.isDisposed) return;
    try {
      final list = await _core.getIntroSegmentsForItem(widget.target.itemId);
      if (!mounted || _teardown.isDisposed || list.isEmpty) return;
      _update(() {
        _persistedIntros = list;
        _skipSegments = _computeSkipSegments();
      });
    } catch (_) {}
  }

  Future<void> _loadMedia3ChaptersAndSegments() async {
    if (!mounted || _teardown.isDisposed) return;

    // 1. Blu-ray playlist metadata chapters already available in widget.blurayMenu.
    final bluray = widget.blurayMenu;
    if (bluray != null && bluray.playlists.isNotEmpty && _chapters.isEmpty) {
      final activePl = bluray.playlists.firstWhere(
        (p) => p.playlistId == bluray.activePlaylistId,
        orElse: () => bluray.playlists.first,
      );
      if (activePl.chapters.isNotEmpty) {
        final mapped = <FiraPlayerChapter>[
          for (final ch in activePl.chapters)
            FiraPlayerChapter(
              index: ch.index,
              title: ch.title,
              start: ch.start,
            ),
        ]..sort((a, b) => a.start.compareTo(b.start));
        _update(() {
          _chapters = mapped;
          _skipSegments = _computeSkipSegments();
        });
      }
    }

    // 2. Direct Mode server chapters + intro/outro segments (Jellyfin/Emby/Plex).
    final directRef = _directMediaRef;
    if (directRef != null) {
      final loaded = await AndroidMedia3Engine.loadDirectChaptersAndSegments(
        core: _core,
        sourceId: directRef.sourceId,
        remoteId: directRef.remoteId,
      );
      if (!mounted || _teardown.isDisposed) return;
      if (loaded.chapters.isNotEmpty || loaded.segments.isNotEmpty) {
        _update(() {
          if (loaded.chapters.isNotEmpty) {
            _chapters = loaded.chapters;
          }
          if (loaded.segments.isNotEmpty) {
            _persistedIntros = [..._persistedIntros, ...loaded.segments];
          }
          _skipSegments = _computeSkipSegments();
        });
      }
    }
  }

  Future<void> _loadChaptersDelayed() async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted || _teardown.isDisposed) return;
    final list = await MpvEngineConfigurator.queryChapters(_player);
    if (mounted && !_teardown.isDisposed && list.isNotEmpty) {
      _update(() {
        _chapters = list;
        _skipSegments = _computeSkipSegments();
      });
    }
  }
}
