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

extension _VideoPlayerSessionAccessors on _VideoPlayerPageState {
  FiraActivePlaybackKernel get _activeKernel =>
      _sessionController.session.backend.activeKernel;
  set _activeKernel(FiraActivePlaybackKernel next) {
    if (next.isMpvKernel) {
      _libmpvBackend.kernel = next;
    }
    _sessionController.updateBackendState(
      _sessionController.generation,
      (s) => s.copyWith(activeKernel: next),
    );
  }

  bool get _androidKernelHandedOff =>
      _sessionController.session.backend.kernelHandedOff;
  set _androidKernelHandedOff(bool value) => _sessionController
      .updateBackendState(
        _sessionController.generation,
        (s) => s.copyWith(kernelHandedOff: value),
      );

  bool get _switchingKernel =>
      _sessionController.session.backend.switchingKernel;

  bool get _checkingDv5Fix => _sessionController.session.backend.checkingDv5Fix;
  set _checkingDv5Fix(bool value) => _sessionController.updateBackendState(
    _sessionController.generation,
    (s) => s.copyWith(checkingDv5Fix: value),
  );

  bool get _switchingEpisode =>
      _sessionController.session.recovery.switchingEpisode;
  bool get _switchingQuality =>
      _sessionController.session.recovery.switchingQuality;
  bool get _handingOffToReplacement =>
      _sessionController.session.recovery.handingOffToReplacement;

  bool get _desiredPlaying => _sessionController.session.intent.desiredPlaying;
  set _desiredPlaying(bool value) => _sessionController.updateIntent(
    _sessionController.generation,
    (i) => i.copyWith(desiredPlaying: value),
  );

  String get _activeStreamUri => _sessionController.session.intent.activeUri;
  Map<String, String>? get _activeHttpHeaders =>
      _sessionController.session.intent.httpHeaders;
  FiraPlaybackStreamInfo? get _playbackStreamInfo =>
      _sessionController.session.streamInfo;
  PlayerQualityPreset get _qualityPreset =>
      _sessionController.session.intent.qualityPreset;
  bool get _trackPrefApplied => _trackController.trackPrefApplied;
  bool get _userChangedAudioTrack => _trackController.userChangedAudioTrack;
  bool get _userChangedSubtitleTrack =>
      _trackController.userChangedSubtitleTrack;
}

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
    int? sessionGen,
  }) async {
    final gen = sessionGen ?? _sessionController.generation;
    if (_teardown.isDisposed ||
        !mounted ||
        _isMedia3Active ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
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
    unawaited(_attachHwdecCurrentObserver());
    if (_secondarySubId != null && _secondarySubId!.isNotEmpty) {
      unawaited(
        _externalSubtitleRegistry.rebindAndResync(
          player: _player,
          externalSubtitles: _mergedExternalSubtitles,
          existingTracks: _tracks.subtitle,
          secondarySubtitleId: _secondarySubId,
          secondarySubPos: _secondarySubPos,
          secondarySubDelaySec: _secondarySubDelaySec,
          secondaryAssOverride: _v042.secondarySubAssOverride,
        ),
      );
    } else {
      unawaited(_preRegisterExternalSubtitlesOnMpv());
    }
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

  Future<void> _loadSeriesSkipPreferences({int? sessionGen}) async {
    final gen = sessionGen ?? _sessionController.generation;
    final seriesKey = resolveSeriesSkipKey(
      target: widget.target,
      queue: widget.queue,
    );
    if (seriesKey == null || _teardown.isDisposed) return;
    final pref = await SeriesSkipPreference.load(_core, seriesKey);
    if (!mounted ||
        _teardown.isDisposed ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    _update(() {
      _seriesSkipPref = pref;
      _skipSegments = _computeSkipSegments();
    });
  }

  Future<void> _loadPersistedIntros({int? sessionGen}) async {
    final gen = sessionGen ?? _sessionController.generation;
    if (widget.target.itemId <= 0 || _teardown.isDisposed) return;
    try {
      final list = await _core.getIntroSegmentsForItem(widget.target.itemId);
      if (!mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen) ||
          list.isEmpty) {
        return;
      }
      _update(() {
        _persistedIntros = list;
        _skipSegments = _computeSkipSegments();
      });
    } catch (_) {}
  }

  Future<void> _loadMedia3ChaptersAndSegments({int? sessionGen}) async {
    final gen = sessionGen ?? _sessionController.generation;
    if (!mounted ||
        _teardown.isDisposed ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }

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
      if (!mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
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

  Future<void> _loadChaptersDelayed({int? sessionGen}) async {
    final gen = sessionGen ?? _sessionController.generation;
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted ||
        _teardown.isDisposed ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    final list = await MpvEngineConfigurator.queryChapters(_player);
    if (mounted &&
        !_teardown.isDisposed &&
        _sessionController.isCurrentGeneration(gen) &&
        list.isNotEmpty) {
      _update(() {
        _chapters = list;
        _skipSegments = _computeSkipSegments();
      });
    }
  }

  void _onBackendFirstFrame(PlaybackLifecycleEvent event) {
    if (_teardown.isDisposed || !mounted) return;
    if (event.kernel == FiraActivePlaybackKernel.androidMedia3) {
      unawaited(
        AppDiagnosticLog.instance.info(
          'Player',
          'Android Media3 first frame confirmed (gen=${event.generation}, ${event.videoWidth ?? 0}x${event.videoHeight ?? 0})',
        ),
      );
    }
  }

  void _onBackendLifecycleFailed(PlaybackLifecycleEvent event) {
    if (_teardown.isDisposed ||
        !mounted ||
        _switchingKernel ||
        _switchingEpisode ||
        _handingOffToReplacement) {
      return;
    }
    if (event.kernel == FiraActivePlaybackKernel.androidMedia3 &&
        _isMedia3Active) {
      final msg =
          event.errorMessage ?? event.errorCode ?? 'Media3 lifecycle failure';
      unawaited(
        AppDiagnosticLog.instance.warn(
          'Player',
          'Media3 lifecycle failed (gen=${event.generation}, $msg) — falling back to libmpv',
        ),
      );
      unawaited(
        _switchPlaybackKernelLive(
          FiraActivePlaybackKernel.libmpvTexture,
          reason: 'libmpv fallback',
        ),
      );
    }
  }

  void _initControllerIfTextureKernel(PlayerEngineSettings settings) {
    final initial = FiraPlaybackBackendResolver.resolveInitialKernel(
      mode: settings.playbackBackendMode,
      isAndroid: !kIsWeb && Platform.isAndroid,
      isDesktop: PcNativeHdrSurfaceController.isDesktopPlatform,
      title: widget.target.title,
      uri: widget.target.uri,
      container: widget.target.container,
      opticalDisc: widget.opticalDisc,
      externalSubtitles: widget.target.externalSubtitles,
      dolbyVisionProfile: widget.target.dolbyVisionProfile,
      dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
      doviBuildCapability:
          _hdrSurfaces.doviBuildCapability ?? MpvDoviCapabilityProbe.cached,
    );
    if (initial == FiraActivePlaybackKernel.libmpvTexture) {
      _ensureTextureVideoController(settings);
    }
  }

  VideoController _ensureTextureVideoController(PlayerEngineSettings settings) {
    ensureMediaKitInitialized();
    return _controller ??= VideoController(
      _player,
      configuration: MpvEngineConfigurator.createVideoControllerConfiguration(
        settings,
      ),
    );
  }

  Future<void> _backendPlay() async {
    if (_teardown.isDisposed) return;
    await _backendCoordinator.play();
  }

  Future<void> _backendPause() async {
    if (_teardown.isDisposed) return;
    await _backendCoordinator.pause();
  }

  Future<void> _backendPlayOrPause() async {
    if (_teardown.isDisposed) return;
    final shouldPause = _playing || (_bufferingVN.value && _desiredPlaying);
    await (shouldPause ? _backendCoordinator.pause() : _backendCoordinator.play());
  }

  Future<void> _backendSeek(Duration pos) async {
    if (_teardown.isDisposed) return;
    _recoveryController.notifySeekStarted();
    await _backendCoordinator.seek(pos);
  }

  Future<void> _backendSetRate(double rate) async {
    if (_teardown.isDisposed) return;
    await _backendCoordinator.setRate(rate);
  }

  Future<void> _backendSetVolume(double vol) async {
    if (_teardown.isDisposed) return;
    await _backendCoordinator.setVolume(vol);
    if (_isMedia3Active &&
        (_androidMedia3!.lastAudioEnhance.nightModeDrc !=
                _audioEnhance.nightModeDrc ||
            _androidMedia3!.lastAudioEnhance.voiceBoost !=
                _audioEnhance.voiceBoost)) {
      await _androidMedia3!.setAudioEnhance(_audioEnhance);
    }
  }

  void _backendSyncBoxFit(FiraVideoFit fit) {
    if (_teardown.isDisposed) return;
    unawaited(
      _backendCoordinator.setVideoTransform(
        PlaybackVideoTransformPolicy(boxFit: fit),
      ),
    );
  }

  Future<void> _backendSetZoom(double scale) async {
    if (_teardown.isDisposed) return;
    await _backendCoordinator.setVideoTransform(
      PlaybackVideoTransformPolicy(zoom: scale),
    );
  }

  void _backendApplySubtitleStyle(SubtitleStyleConfig style) {
    if (_isMedia3Active) {
      unawaited(_backendCoordinator.applySubtitleStyle(style));
    }
  }

  Future<void> _backendSyncAspectRatio(FiraAspectRatioPreset preset) async {
    if (!_isMedia3Active) return;
    await _backendCoordinator.setVideoTransform(
      PlaybackVideoTransformPolicy(
        aspectRatio: preset,
        boxFit: preset == FiraAspectRatioPreset.auto ? _videoFit : null,
      ),
    );
    if (_isMedia3Active) {
      final settings = ref.read(playerEngineSettingsProvider);
      await _backendCoordinator.setAudioPolicy(
        PlaybackAudioPolicy(
          passthroughMode: settings.effectiveAudioPassthroughMode,
          channelMode: settings.audioChannelMode,
          pitchCorrection: settings.audioPitchCorrection,
          enhance: _audioEnhance,
          audioDelaySec: _audioDelaySec,
          subDelaySec: _subDelaySec,
        ),
      );
    }
  }

  int? _currentAudioIndexForReopen() {
    final tracks = _tracks.audio
        .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
        .toList(growable: false);
    final id = _activeTrack.audio.id;
    final index = tracks.indexWhere((track) => track.id == id);
    return index >= 0 ? index : null;
  }

  int? _currentSubtitleIndexForReopen() {
    if (_activeTrack.subtitle.id == 'no') return -1;
    final tracks = _tracks.subtitle
        .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
        .toList(growable: false);
    final id = _activeTrack.subtitle.id;
    final index = tracks.indexWhere((track) => track.id == id);
    return index >= 0 ? index : null;
  }

  Future<bool> _reopenActiveStreamForQuality({
    required String uri,
    required Duration startPosition,
    required bool autoPlay,
    required PlayerEngineSettings engineSettings,
    int? sessionGen,
    Map<String, String>? httpHeaders,
    bool overrideHttpHeaders = false,
    List<FiraExternalSubtitle>? externalSubtitles,
    PlaybackDeliveryContext? deliveryContext,
  }) async {
    final gen = sessionGen ?? _sessionController.generation;
    bool isStale() =>
        _teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(gen);
    if (isStale()) return false;
    _resetTrackRestoreState(clearPostSwitchTracks: true, clearDv5Flags: true);
    final effectiveHeaders =
        overrideHttpHeaders ? httpHeaders : (httpHeaders ?? _activeHttpHeaders);
    final reopenHandoff = _trackController.captureHandoffIdentities(
      activeTrack: _activeTrack,
      availableTracks: _tracks,
      knownIdentities: _androidMedia3?.trackIdentitiesById,
      activeExternalSubUri:
          _androidMedia3?.externalSubtitleUriForTrack(_activeTrack.subtitle),
    );
    if (_isMedia3Active) {
      final allowInsecure = await AndroidMedia3Engine.resolveAllowInsecureTls(
        core: _core, uri: uri, directSourceId: _directMediaRef?.sourceId,
      );
      if (isStale() || !_isMedia3Active) return false;
      final selectedExtSubUri = _androidMedia3!.externalSubtitleUriForTrack(
        _activeTrack.subtitle,
      );
      final openRes = await _androidMedia3!.openWithResult(
        uri: uri,
        httpHeaders: effectiveHeaders,
        start: startPosition,
        autoPlay: autoPlay,
        externalSubtitles: externalSubtitles ?? _mergedExternalSubtitles,
        cacheEnabled: engineSettings.diskCacheEnabled,
        cacheMaxBytes: engineSettings.diskCacheMaxGb * 1024 * 1024 * 1024,
        allowInsecureTls: allowInsecure,
        audioPassthroughMode: engineSettings.effectiveAudioPassthroughMode,
        initialAudioIndex: _currentAudioIndexForReopen(),
        initialSubtitleIndex: selectedExtSubUri != null
            ? null
            : _currentSubtitleIndexForReopen(),
        initialAudioIdentity: reopenHandoff.audioIdentity,
        initialSubtitleIdentity:
            selectedExtSubUri != null ? null : reopenHandoff.subtitleIdentity,
        selectedExternalSubUri: selectedExtSubUri,
      );
      if (isStale()) return false;
      _backendCoordinator.rebindGeneration(gen);
      return openRes.accepted;
    }
    _externalSubtitleRegistry.clearForMediaReopen();
    final opened = await openPlayerMediaTarget(
      player: _player,
      target: _buildResumeTargetForUri(
        uri,
        startPosition,
        externalSubtitles: externalSubtitles,
        deliveryContext: deliveryContext,
      ),
      engineSettings: engineSettings,
      autoPlay: autoPlay,
      isMounted: () => mounted && _sessionController.isCurrentGeneration(gen),
      isDisposed: () => _teardown.isDisposed,
      teardown: _teardown,
      httpHeaders: effectiveHeaders,
      opticalDisc: widget.opticalDisc,
      bluraySettings: ref.read(blurayMenuSettingsProvider),
      subtitleStyle: ref.read(subtitleStyleConfigProvider),
      startFromBeginning: false,
      deferExternalSubtitleMount: true,
      preserveNativeHdrSurfaceProps: _isAndroidMpvHdrActive,
      preservePcNativeHdrSurfaceProps: _isPcNativeHdrActive,
      preserveAdrenoHdrComputePeak: _isPcNativeHdrAdreno,
    );
    if (!opened || isStale()) return false;
    _backendCoordinator.rebindGeneration(gen);
    unawaited(
      _reapplyLibmpvPlaybackStateAfterOpen(
        engineSettings,
        restoreDelaysAndVolume: true,
        sessionGen: gen,
      ),
    );
    return true;
  }

  void _cancelMedia3Subs() {
    for (final s in _media3Subs) {
      unawaited(s.cancel());
    }
    _media3Subs.clear();
  }

  Future<void> _disposeAndroidMedia3Only() async {
    _cancelMedia3Subs();
    final backend = _media3Backend;
    _media3Backend = null;
    if (backend != null) {
      await backend.dispose();
    }
    final m3 = _androidMedia3;
    _androidMedia3 = null;
    if (m3 != null) {
      await m3.dispose();
    }
  }
}
