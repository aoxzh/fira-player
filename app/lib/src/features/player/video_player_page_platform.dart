// Platform session wiring (Android MediaSession / Windows SMTC, Android 24p AFR,
// Direct Mode live playback writeback) & Foldable Tabletop Mode layout builder.

part of 'video_player_page.dart';

extension _VideoPlayerPlatformWiring on _VideoPlayerPageState {
  void _handleLibmpvTracksEvent(Tracks nextTracks) {
    _tracks = nextTracks;
    if (shouldRunInitialVideoStreamProbe(
      alreadyProbed: _initialVideoProbeRan,
      tracks: nextTracks,
    )) {
      _initialVideoProbeRan = true;
      unawaited(_maybeApplyAndroidDolbyVisionProfile5Fix());
    }

    final pendingAudio = _pendingPostSwitchAudio;
    if (pendingAudio != null) {
      final matchedAudio =
          matchAudioTrackAfterKernelSwitch(nextTracks.audio, pendingAudio);
      if (matchedAudio != null) {
        _pendingPostSwitchAudio = null;
        unawaited(_backendSelectAudioTrack(matchedAudio));
      }
    }

    final pendingSubtitle = _pendingPostSwitchSubtitle;
    if (pendingSubtitle != null) {
      final matchedSubtitle = matchSubtitleTrackAfterKernelSwitch(
        nextTracks.subtitle,
        pendingSubtitle,
      );
      if (matchedSubtitle != null) {
        _pendingPostSwitchSubtitle = null;
        unawaited(_selectSubtitleTrack(matchedSubtitle, persistPref: false));
      }
    }

    if (_trackPrefApplied || !hasRealMediaTracks(nextTracks)) return;
    final selectableAudio =
        nextTracks.audio.where((t) => t.id != 'auto' && t.id != 'no').length;
    final selectableSubtitle =
        nextTracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').length;
    if (selectableAudio == 0 && selectableSubtitle == 0) return;

    final signature = [
      ...nextTracks.video.map((t) => '${t.id}:${t.codec}'),
      ...nextTracks.audio.map((t) => '${t.id}:${t.language}:${t.codec}'),
      ...nextTracks.subtitle.map((t) => '${t.id}:${t.language}:${t.codec}'),
    ].join('|');
    if (signature == _lastTrackRestoreSignature) {
      _sameTrackRestoreSignatureCount++;
    } else {
      _lastTrackRestoreSignature = signature;
      _sameTrackRestoreSignatureCount = 1;
    }

    final debounceDelay = _sameTrackRestoreSignatureCount >= 2
        ? const Duration(milliseconds: 180)
        : const Duration(milliseconds: 650);
    _scheduleTrackRestore(debounceDelay);
  }

  void _scheduleTrackRestore(Duration delay) {
    _trackRestoreDebounce?.cancel();
    _trackRestoreDebounce = Timer(delay, () {
      if (!mounted ||
          _teardown.isDisposed ||
          _switchingKernel ||
          _switchingEpisode ||
          _trackPrefApplied) {
        return;
      }
      _trackPrefApplied = true;
      unawaited(
        _restoreTrackPreferences(_tracks).then((ok) {
          if (!ok && mounted && !_teardown.isDisposed) {
            _trackPrefApplied = false;
          }
        }),
      );
    });
  }

  void _resetTrackRestoreState({
    bool clearPostSwitchTracks = false,
    bool clearDv5Flags = false,
  }) {
    _trackRestoreDebounce?.cancel();
    _trackRestoreDebounce = null;
    _trackPrefApplied = false;
    _lastTrackRestoreSignature = null;
    _sameTrackRestoreSignatureCount = 0;
    if (clearPostSwitchTracks) {
      _pendingPostSwitchAudio = null;
      _pendingPostSwitchSubtitle = null;
    }
    if (clearDv5Flags) {
      _v042.doviGpuNextVerifyTimer?.cancel();
      _v042.doviGpuNextVerifyTimer = null;
      _androidDv5FixApplied = false;
      _v042.doviGpuNextFallbackVerified = false;
      _initialVideoProbeRan = false;
      if (ref.read(playerEngineSettingsProvider).hwdecMode !=
          FiraHwdecMode.software) {
        _hwdecWatcher.setSuppressed(false);
      }
    }
  }

  bool get _hasSkipPrev =>
      widget.onPreviousChannel != null || (_queue?.hasPrevious ?? false);

  bool get _hasSkipNext =>
      widget.onNextChannel != null || (_queue?.hasNext ?? false);

  void _zapPrevious() {
    if (widget.onPreviousChannel != null) { widget.onPreviousChannel!(); return; }
    final prevIdx = _queue?.previousIndex;
    if (prevIdx != null) unawaited(_playQueuedEpisode(prevIdx));
  }

  void _zapNext() {
    if (widget.onNextChannel != null) { widget.onNextChannel!(); return; }
    final nextIdx = _queue?.nextIndex;
    if (nextIdx != null) unawaited(_playQueuedEpisode(nextIdx));
  }

  void _handlePlaybackCompleted() {
    unawaited(_persistAndAutoCleanOnCompletion());
    final queue = _queue;
    if (queue != null && queue.loopMode == FiraQueueLoopMode.one) {
      _playbackEndedVN.value = false;
      unawaited(_backendSeek(Duration.zero).then((_) => _backendPlay()));
      return;
    }
    final canAutoNext =
        _seriesSkipPref.autoNext &&
        queue != null &&
        queue.nextIndex != null &&
        !_autoNextDismissed &&
        _autoNextTimer == null &&
        !_discMenuInteractive &&
        !_androidPip.isInPipMode.value;
    if (canAutoNext) {
      _triggerAutoNextCountdown();
      return;
    }
    if (!_discMenuInteractive && !_androidPip.isInPipMode.value) {
      _osdVisibleVN.value = false;
      _playbackEndedVN.value = true;
    }
  }

  Future<void> _replayFromEndScreen() async {
    if (_teardown.isDisposed) return;
    _playbackEndedVN.value = false;
    await _backendSeek(Duration.zero);
    await _backendPlay();
  }

  bool _shouldAllowImmediateTvExit() {
    if (!mounted) return true;
    if (!context.uiProfile.isTv) return true;
    if (_playbackEndedVN.value || _playbackErrorVN.value != null) {
      return true;
    }
    if (_tvBackGuard.handleBackPress(DateTime.now())) {
      return true;
    }
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    final msg = switch (locale.languageCode) {
      'zh' when isHant => '再按一次返回鍵退出播放',
      'zh' => '再按一次返回键退出播放',
      'ja' => 'もう一度戻るボタンを押すと終了します',
      _ => 'Press Back again to exit',
    };
    _showTransient(
      FiraTransientFeedback(
        icon: Icons.exit_to_app_rounded,
        label: msg,
        accentColor: FiraPalette.darkFlameGold,
      ),
    );
    return false;
  }

  void _triggerAutoNextCountdown() {
    final queue = _queue;
    final nextIdx = queue?.nextIndex;
    final currentUid = queue?.currentItem?.uid;
    final nextUid = nextIdx != null && queue != null
        ? queue.items[nextIdx].uid
        : null;
    if (!_seriesSkipPref.autoNext ||
        queue == null ||
        nextIdx == null ||
        _autoNextDismissed ||
        _autoNextTimer != null ||
        _discMenuInteractive ||
        _androidPip.isInPipMode.value) {
      return;
    }
    _update(() => _autoNextSecondsLeft = 8);
    _autoNextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final left = (_autoNextSecondsLeft ?? 1) - 1;
      if (left <= 0) {
        t.cancel();
        _autoNextTimer = null;
        final currentQueue = _queue;
        if (currentQueue == null ||
            currentQueue.currentItem?.uid != currentUid) {
          _update(() => _autoNextSecondsLeft = null);
          return;
        }
        final int? resolvedIndex;
        if (nextUid == null) {
          resolvedIndex = currentQueue.resolveAutoNextIndex();
        } else if (nextIdx < currentQueue.items.length &&
            currentQueue.items[nextIdx].uid == nextUid) {
          resolvedIndex = nextIdx;
        } else {
          final matchedIdx = currentQueue.items.indexWhere(
            (item) => item.uid == nextUid,
          );
          resolvedIndex = matchedIdx >= 0 ? matchedIdx : null;
        }
        if (resolvedIndex != null && resolvedIndex >= 0) {
          unawaited(_playQueuedEpisode(resolvedIndex));
        } else {
          _update(() => _autoNextSecondsLeft = null);
        }
      } else {
        _update(() => _autoNextSecondsLeft = left);
      }
    });
  }

  void _cancelAutoNextForQueueMutation() {
    final hadAutoNext = _autoNextTimer != null || _autoNextSecondsLeft != null;
    _autoNextTimer?.cancel();
    _autoNextTimer = null;
    if (hadAutoNext && mounted && !_teardown.isDisposed) {
      _update(() => _autoNextSecondsLeft = null);
    }
  }

  void _cancelAutoNext() {
    _autoNextTimer?.cancel();
    _autoNextTimer = null;
    _update(() {
      _autoNextSecondsLeft = null;
      _autoNextDismissed = true;
    });
  }

  void _flashTimeHud() {
    if (_locked) return;
    _timeHudTimer?.cancel();
    _timeHudFlashVN.value = true;
    _timeHudTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted && !_teardown.isDisposed) {
        _timeHudFlashVN.value = false;
      }
    });
  }

  void _seekRelative(Duration delta, {bool showCenterFeedback = true}) {
    final dur = _durationVN.value;
    final maxPos = dur > Duration.zero ? dur : const Duration(hours: 24);
    final raw = _positionVN.value + delta;
    final clamped = raw.isNegative ? Duration.zero : (raw > maxPos ? maxPos : raw);
    unawaited(_backendSeek(clamped));
    _syncPlay.sendSeek(clamped, playing: _playing);
    _syncPlatformMediaSession(force: true, overridePosition: clamped);
    if (showCenterFeedback) _showTransient(buildSeekFeedback(delta, clamped));
  }

  void _setVolumeLevel(double target) =>
      _applyHybridVolumeLevel(target, showFeedback: true);

  void _toggleMute() => _setVolumeLevel(_volume > 0 ? (_preMuteVolume = _volume) * 0 : (_preMuteVolume > 0 ? _preMuteVolume : 100.0));

  void _setPlaybackSpeed(double nextSpeed, {bool showFeedback = false}) {
    _update(() => _speed = nextSpeed);
    unawaited(_backendSetRate(nextSpeed));
    _syncPlatformMediaSession(force: true);
    if (ref.read(playerEngineSettingsProvider).rememberSpeed) {
      _persistEngineSettings((s) => s.copyWith(lastPlaybackSpeed: nextSpeed));
    }
    if (showFeedback) _showTransient(buildSpeedFeedback(nextSpeed));
  }

  void _stepSpeed(int stepDelta) {
    var idx = _VideoPlayerPageState._speedSteps.indexWhere((s) => (s - _speed).abs() < 0.01);
    if (idx < 0) idx = 2;
    _setPlaybackSpeed(
      _VideoPlayerPageState._speedSteps[(idx + stepDelta).clamp(0, _VideoPlayerPageState._speedSteps.length - 1)],
      showFeedback: true,
    );
  }

  void _handleDoubleTapPlayPause() {
    final willPlay = _togglePlayPauseWithSyncPlay();
    _showTransient(buildPlayPauseFeedback(willPlay));
    _revealOsd();
  }

  Future<void> _persistProgress({bool fromDispose = false}) async {
    if (isIsolatedNsfwItemUid(widget.target.itemUid)) return;
    final posMs = _positionVN.value.inMilliseconds;
    final durMs = _durationVN.value.inMilliseconds > 0
        ? _durationVN.value.inMilliseconds
        : widget.target.durationMs;
    if (posMs <= 0 && !fromDispose) return;
    if (posMs > 0) _maybeTriggerScrobble(_positionVN.value);
    try {
      await reportPlaybackProgressToCore(
        core: _core,
        target: widget.target,
        positionMs: posMs,
        durationMs: durMs,
        isPaused: !_playing,
        isStopped: fromDispose,
      );
      _maybeAutoCleanAfterProgressPersisted(posMs: posMs, durMs: durMs);
      if (fromDispose) {
        unawaited(Future.microtask(() { try { _refreshTickNotifier.bump(); } catch (_) {} }));
        _autoSyncController.onPlaybackStopped();
      } else if (mounted && !_teardown.isDisposed) {
        _refreshTickNotifier.bump();
      }
    } catch (_) {}
  }

  Future<void> _startPlatformMediaSession(PlayerEngineSettings settings) async {
    if (_teardown.isDisposed) return;
    final dur = _durationVN.value > Duration.zero
        ? _durationVN.value
        : Duration(milliseconds: widget.target.durationMs.clamp(0, 1 << 40));
    void handlePlay() { if (!_teardown.isDisposed) { unawaited(_backendPlay()); _syncPlay.sendPlay(_positionVN.value); } }
    void handlePause() { if (!_teardown.isDisposed) { unawaited(_backendPause()); _syncPlay.sendPause(_positionVN.value); } }
    void handleToggle() { if (!_teardown.isDisposed) _handleDoubleTapPlayPause(); }
    void handleSeekTo(Duration pos) {
      if (_teardown.isDisposed) return;
      final maxDur = _durationVN.value;
      final clamped = maxDur > Duration.zero && pos > maxDur ? maxDur : pos;
      unawaited(_backendSeek(clamped));
      _syncPlay.sendSeek(clamped, playing: _playing);
      _syncPlatformMediaSession(force: true, overridePosition: clamped);
    }
    void handleSeekRel(Duration d) { if (!_teardown.isDisposed) _seekRelative(d); }
    void handleNext() { if (!_teardown.isDisposed) _zapNext(); }
    void handlePrev() { if (!_teardown.isDisposed) _zapPrevious(); }
    void handleStop() { if (!_teardown.isDisposed && mounted) unawaited(_exitPlayer()); }

    if (!_isSensitivePlayback && widget.target.itemId > 0) {
      try {
        final extra = await _core.getMediaExtraMetadata(widget.target.itemId);
        if (extra.isNsfw) {
          _isSensitivePlayback = true;
          _resolvedArtworkUrl = null;
        }
      } catch (_) {}
    }
    unawaited(_platformSession.startMediaSession(
      target: widget.target, backgroundAudioEnabled: settings.backgroundAudioPlayback,
      isPlaying: _playing, position: _positionVN.value, duration: dur, speed: _speed,
      canSkipNext: _hasSkipNext, canSkipPrev: _hasSkipPrev,
      artworkUrl: _isSensitivePlayback ? null : _resolvedArtworkUrl,
      isSensitive: _isSensitivePlayback,
      onPlay: handlePlay, onPause: handlePause, onTogglePlayPause: handleToggle,
      onSeekTo: handleSeekTo, onSeekRelative: handleSeekRel,
      onNext: handleNext, onPrevious: handlePrev, onStop: handleStop,
      getCurrentVolume: () => _volume,
      onSetVolume: (next) {
        if (!_teardown.isDisposed) _applyHybridVolumeLevel(next);
      },
    ));
    if (_desktopPlatform.isDesktopMediaSessionSupported) {
      unawaited(_desktopMediaSub?.cancel());
      _desktopMediaSub = _desktopPlatform.bindMediaActions(
        onPlay: handlePlay, onPause: handlePause, onTogglePlayPause: handleToggle,
        onSeekTo: handleSeekTo, onSeekRelative: handleSeekRel,
        onNext: handleNext, onPrevious: handlePrev, onStop: handleStop,
      );
      unawaited(_desktopPlatform.startMediaSession(
        title: _isSensitivePlayback
            ? FiraMediaSessionBridge.redactedTitle
            : widget.target.title,
        subtitle: _isSensitivePlayback ? '' : widget.target.subtitle,
        artworkUrl: _isSensitivePlayback ? null : _resolvedArtworkUrl,
        duration: dur,
        isPlaying: _playing, position: _positionVN.value, speed: _speed,
        canSkipNext: _hasSkipNext, canSkipPrev: _hasSkipPrev,
        isSensitive: _isSensitivePlayback,
      ));
    }
    if (!_isSensitivePlayback) {
      unawaited(_fetchMediaSessionArtworkIfNeeded());
    }
  }

  void _syncPlatformMediaSession({
    bool force = false,
    Duration? overridePosition,
    Duration? duration,
    String? artworkUrl,
    bool? backgroundAudioEnabled,
  }) {
    if (_teardown.isDisposed) return;
    final pos = overridePosition ?? _positionVN.value;
    final safeArtwork = _isSensitivePlayback ? null : artworkUrl;
    unawaited(_platformSession.syncPlaybackState(
      isPlaying: _playing, position: pos, speed: _speed,
      canSkipNext: _hasSkipNext, canSkipPrev: _hasSkipPrev,
      duration: duration, artworkUrl: safeArtwork,
      backgroundAudioEnabled: backgroundAudioEnabled, force: force,
      isSensitive: _isSensitivePlayback,
    ));
    if (_desktopPlatform.isDesktopMediaSessionSupported) {
      unawaited(_desktopPlatform.updateMediaSession(
        isPlaying: _playing, position: pos, speed: _speed,
        canSkipNext: _hasSkipNext, canSkipPrev: _hasSkipPrev,
        duration: duration, artworkUrl: safeArtwork, force: force,
        isSensitive: _isSensitivePlayback,
      ));
    }
  }

  void _onDesktopPipChanged() {
    if (!mounted || _teardown.isDisposed) return;
    if (_desktopPlatform.isPipActive) _osdVisibleVN.value = false;
    _update(() {});
  }

  Future<void> _toggleDesktopPip() async {
    if (_teardown.isDisposed) return;
    if (_desktopPlatform.isPipSupported) {
      if (_desktopPlatform.isPipActive) {
        await _desktopPlatform.exitDesktopPip();
        return;
      }
      if (_fullscreen.isFullScreen) {
        await _fullscreen.restoreIfNeeded();
      }
      final w = _videoWidth ?? 16;
      final h = _videoHeight ?? 9;
      final ratio = (w > 0 && h > 0) ? (w / h) : (16.0 / 9.0);
      if (await _desktopPlatform.enterDesktopPip(aspectRatio: ratio)) {
        _osdVisibleVN.value = false;
      }
      return;
    }
    await _toggleMiniWindow();
  }

  Future<void> _maybeApplyAutoFrameRate() async {
    if (_teardown.isDisposed || !mounted) return;
    final settings = ref.read(playerEngineSettingsProvider);
    if (!settings.autoFrameRateMatching) {
      if (_platformSession.isAfrActive) {
        await _platformSession.restoreDefaultFrameRate();
      }
      if (_desktopPlatform.isAfrActive) {
        await _desktopPlatform.restoreDisplayMode();
        if (!_teardown.isDisposed) _platformSession.afrStatusVN.value = FiraAfrStatus.inactive;
      }
      return;
    }
    final fps = _isMedia3Active
        ? (_telemetryVN.value.actualFps ?? _activeTrack.video.fps)
        : (await queryPlayerVideoFps(_player) ??
              _telemetryVN.value.actualFps ??
              _activeTrack.video.fps);
    if (_teardown.isDisposed || !mounted || fps == null) return;
    if (_desktopPlatform.isAfrSupported) {
      final status = await _desktopPlatform.maybeApplyAfr(
        videoFps: fps, enabled: settings.autoFrameRateMatching,
      );
      if (!_teardown.isDisposed) _platformSession.afrStatusVN.value = status;
      return;
    }
    await _platformSession.maybeApplyAfr(
      videoFps: fps,
      enabled: settings.autoFrameRateMatching,
      allowNonSeamless: settings.afrAllowNonSeamless,
    );
  }

  void _onEngineSettingsSyncedInPlayer() {
    if (_teardown.isDisposed || !mounted) return;
    final settings = ref.read(playerEngineSettingsProvider);
    _hwdecWatcher.updateRequestedMode(settings.hwdecMode);
    unawaited(
      _platformSession.setBackgroundAudioEnabled(
        settings.backgroundAudioPlayback,
      ),
    );
    unawaited(_maybeApplyAutoFrameRate());

    // Live 1-tap kernel switch when user changes playbackBackendMode in-player.
    final desired = FiraPlaybackBackendResolver.resolveInitialKernel(
      mode: settings.playbackBackendMode,
      isAndroid: !kIsWeb && Platform.isAndroid,
      isDesktop: PcNativeHdrSurfaceController.isDesktopPlatform,
      title: widget.target.title,
      uri: _activeStreamUri,
      container: widget.target.container,
      opticalDisc: widget.opticalDisc,
      externalSubtitles: _mergedExternalSubtitles,
      dolbyVisionProfile: widget.target.dolbyVisionProfile,
      dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
      windowsNativeHdrAvailable: _isPcNativeHdrActive,
      hasHdrOrDvHint:
          _telemetryVN.value.dolbyVisionProfile != null ||
          (_telemetryVN.value.videoGamma?.toLowerCase() == 'pq') ||
          (_telemetryVN.value.videoGamma?.toLowerCase() == 'hlg'),
    );
    if (desired != _activeKernel) {
      unawaited(
        _switchPlaybackKernelLive(
          desired,
          reason: desired.shortTag,
        ),
      );
      return;
    }
    if (_isMedia3Active) {
      unawaited(_backendSyncAspectRatio(settings.aspectRatio));
      unawaited(_syncMedia3AudioSettingsV042(settings));
    }
    unawaited(_maybeApplyAndroidDolbyVisionProfile5Fix(forceRecheck: true));
  }

  Future<void> _maybeApplyAndroidDolbyVisionProfile5Fix({
    bool forceRecheck = false,
  }) async {
    if (_teardown.isDisposed ||
        !mounted ||
        _isMedia3Active ||
        _switchingKernel ||
        _checkingDv5Fix) {
      return;
    }
    _checkingDv5Fix = true;
    try {
      final settings = ref.read(playerEngineSettingsProvider);
      // On Android in Auto mode, if libmpv probes Dolby Vision or HDR10/HLG metadata
      // from a file whose filename had no DV/HDR tags (e.g. Pachinko - S02E07.mp4),
      // automatically escalate to native Media3 SurfaceView hardware DV / 10-bit HDR!
      if (!kIsWeb &&
          Platform.isAndroid &&
          !_androidKernelHandedOff &&
          settings.playbackBackendMode == FiraPlaybackBackendMode.auto) {
        final snap = await MpvEngineConfigurator.queryTelemetry(_player);
        if (_teardown.isDisposed || !mounted || _isMedia3Active || _switchingKernel) return;
        final activeSub = _activeTrack.subtitle;
        final activeSubStr =
            '${activeSub.codec ?? ''} ${activeSub.title ?? ''}'.toLowerCase();
        final activeSubIsAss =
            activeSub.id != 'no' &&
            (activeSubStr.contains('ass') || activeSubStr.contains('ssa'));
        if (!_isAndroidMpvHdrActive &&
            !FiraPlaybackBackendResolver.hasStyledAssSubtitle(
              _mergedExternalSubtitles,
            ) &&
            await FiraPlaybackBackendResolver
            .shouldAutoEscalateAndroidToMedia3Async(
          mode: settings.playbackBackendMode,
          isAndroid: true,
          isOpticalDisc: FiraPlaybackBackendResolver.isOpticalDiscTarget(
            uri: _activeStreamUri,
            container: widget.target.container,
            opticalDisc: widget.opticalDisc,
          ),
          alreadyHandedOff: _androidKernelHandedOff,
          dolbyVisionProfile: snap.dolbyVisionProfile,
          targetDolbyVisionProfile: widget.target.dolbyVisionProfile,
          dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
          videoGamma: snap.videoGamma,
          colorMatrix: snap.colorMatrix,
          activeSubtitleIsAss: activeSubIsAss,
        )) {
          if (_teardown.isDisposed ||
              !mounted ||
              _isMedia3Active ||
              _switchingKernel) {
            return;
          }
          await _switchPlaybackKernelLive(
            FiraActivePlaybackKernel.androidMedia3,
            reason: (snap.dolbyVisionProfile ?? widget.target.dolbyVisionProfile) != null
                ? 'Media3 · Hardware Dolby Vision'
                : 'Media3 · True 10-bit HDR',
          );
          return;
        }
        if (!_isAndroidMpvHdrActive &&
            !_hdrSurfaces.androidMpvHdrFallbackAttempted &&
            await FiraPlaybackBackendResolver
                .shouldAutoEscalateAndroidToMpvHdr10Async(
              mode: settings.playbackBackendMode,
              isAndroid: true,
              alreadyHandedOff: _androidKernelHandedOff,
              dolbyVisionProfile: snap.dolbyVisionProfile,
              targetDolbyVisionProfile: widget.target.dolbyVisionProfile,
            )) {
          await _switchPlaybackKernelLive(
            FiraActivePlaybackKernel.androidMpvHdr10,
            reason: 'libmpv · HDR10',
          );
          return;
        }
      }

      if (!forceRecheck && _androidDv5FixApplied) return;
      final wasSuppressed = _hwdecWatcher.suppressed;
      _hwdecWatcher.setSuppressed(true);
      var outcomeHandled = false;
      try {
        final outcome =
            await MpvEngineConfigurator.applyDolbyVisionProfile5FixDetailed(
              _player,
              settings: settings,
              preOpenDolbyVisionProfile: widget.target.dolbyVisionProfile,
              preferHdr10Output: _isAndroidMpvHdrActive,
              buildCapabilityOverride: _hdrSurfaces.doviBuildCapability,
            );
        _hdrSurfaces.doviBuildCapability =
            outcome.buildCapability ?? _hdrSurfaces.doviBuildCapability;
        outcomeHandled = true;
        _handleDoviP5FixOutcome(
          outcome.result,
          settings: settings,
          buildCapability: outcome.buildCapability,
        );
      } finally {
        if (!outcomeHandled &&
            !_androidDv5FixApplied &&
            settings.hwdecMode != FiraHwdecMode.software) {
          _hwdecWatcher.setSuppressed(wasSuppressed);
        }
      }
    } finally {
      _checkingDv5Fix = false;
    }
  }

  void _maybeReportDirectLiveProgress({bool force = false}) {
    if (_teardown.isDisposed || _directMediaRef == null || _switchingKernel || _switchingEpisode || _handingOffToReplacement) return;
    final posMs = _positionVN.value.inMilliseconds;
    if (posMs <= 0 && !force) return;
    final now = DateTime.now();
    if (!force &&
        now.difference(_lastDirectReportAt) < const Duration(seconds: 10)) {
      return;
    }
    _lastDirectReportAt = now;
    final durMs = _durationVN.value.inMilliseconds > 0
        ? _durationVN.value.inMilliseconds
        : widget.target.durationMs;
    unawaited(
      reportPlaybackProgressToCore(
        core: _core,
        target: widget.target,
        positionMs: posMs,
        durationMs: durMs,
        isPaused: !_playing,
        isStopped: false,
      ).catchError((_) => false),
    );
  }

  void _toggleTabletopMode() {
    final adaptive = FiraAdaptiveInfo.of(context);
    final current = _tabletopOverride ?? adaptive.isTabletop;
    _update(() => _tabletopOverride = !current);
  }

  Widget _buildSharedVideoSurface() {
    if (_usesTransparentNativeSurface) {
      // Native 10-bit HDR / Hardware Dolby Vision surface sits directly beneath
      // Flutter's transparent composited layer (Media3 SurfaceView on Android,
      // D3D11 child HWND on Windows, Metal EDR layer on macOS).
      return KeyedSubtree(
        key: _videoSurfaceKey,
        child: const ColoredBox(color: Colors.transparent),
      );
    }
    final ctrl = _controller;
    if (ctrl == null) {
      return KeyedSubtree(
        key: _videoSurfaceKey,
        child: const ColoredBox(color: Colors.black),
      );
    }
    return KeyedSubtree(
      key: _videoSurfaceKey,
      child: RepaintBoundary(
        child: Video(
          controller: ctrl,
          controls: NoVideoControls,
          fit: _videoFit.boxFit,
          // Single authoritative subtitle renderer: native libmpv/libass.
          // Prevents conflicting/oversized Flutter SubtitleView overlay.
          subtitleViewConfiguration: const SubtitleViewConfiguration(
            visible: false,
          ),
        ),
      ),
    );
  }

  Widget _buildTabletopView(
    BuildContext context, {
    required bool hasPrev,
    required bool hasNext,
  }) {
    final topViewport = Stack(
      fit: StackFit.expand,
      children: [
        _buildSharedVideoSurface(),
        DanmakuOverlay(
          items: _danmakuItems,
          positionListenable: _positionVN,
          config: _danmakuConfig,
          playbackSpeed: _speedBoostActive ? _boostRate : _speed,
        ),
        ValueListenableBuilder<double>(
          valueListenable: _brightnessVN,
          builder: (_, b, _) => (!_usesNativeBrightness && b < 0.999)
              ? IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(
                      alpha: (1.0 - b).clamp(0.0, 0.85),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: _bufferingVN,
          builder: (_, buffering, _) => buffering
              ? const IgnorePointer(
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: FiraPalette.darkAccent,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        if (_showStatsHud)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 56,
            left: FiraSpacing.md,
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  _telemetryVN,
                  _platformSession.afrStatusVN,
                  _v042.proxyDiagnosticsVN,
                ]),
                builder: (_, _) => VideoPlayerStatsHud(
                  viaProxy: widget.target.viaProxy,
                  container: widget.target.container,
                  fileSizeBytes: widget.target.sizeBytes,
                  videoWidth: _videoWidth,
                  videoHeight: _videoHeight,
                  videoParams: _videoParams,
                  activeTrack: _activeTrack,
                  telemetry: _telemetryVN.value,
                  afrStatus: _platformSession.afrStatusVN.value,
                  proxyDiagnostics: _v042.proxyDiagnosticsVN.value,
                  streamInfo: _playbackStreamInfo,
                  versionLabel: widget.target.title,
                  qualityPreset: _qualityPreset,
                  speed: _speedBoostActive ? _boostRate : _speed,
                  volume: _volumeVN.value,
                  position: _positionVN.value,
                  duration: _durationVN.value,
                  buffer: _bufferVN.value,
                  onClose: _toggleStatsHud,
                ),
              ),
            ),
          ),
      ],
    );

    return ValueListenableBuilder<FiraAfrStatus>(
      valueListenable: _platformSession.afrStatusVN,
      builder: (_, afrStatus, _) => PlayerTabletopLayout(
        videoViewport: topViewport,
        target: widget.target,
        osdVisibleListenable: _osdVisibleVN,
        timelineListenable: _timelineListenable,
        positionVN: _positionVN,
        durationVN: _durationVN,
        bufferVN: _bufferVN,
        playingListenable: _playingVN,
        volumeListenable: _volumeVN,
        brightnessListenable: _brightnessVN,
        speed: _speed,
        speedSteps: _VideoPlayerPageState._speedSteps,
        videoFit: _videoFit,
        tracks: _tracks,
        activeTrack: _activeTrack,
        videoEq: _videoEq,
        chapters: _chapters,
        queue: _queue,
        afrBadgeLabel: afrStatus.badgeLabel,
        sliderDragMsListenable: _sliderDragMsVN,
        onTapTopViewport: () {
          _osdVisibleVN.value = !_osdVisibleVN.value;
          if (_osdVisibleVN.value) _scheduleHideOsd();
        },
        onBack: () => unawaited(_exitPlayer()),
        onExitTabletopMode: _toggleTabletopMode,
        onPlayOrPause: _togglePlayPauseWithSyncPlay,
        onSeekRelative: _seekRelative,
        onSliderStart: () => _hideTimer?.cancel(),
        onSliderChange: (v) => _sliderDragMsVN.value = v,
        onSliderEnd: (v) {
          _sliderDragMsVN.value = null;
          final targetPos = Duration(milliseconds: v.round());
          unawaited(_backendSeek(targetPos));
          _syncPlay.sendSeek(targetPos, playing: _playing);
          _syncPlatformMediaSession(force: true, overridePosition: targetPos);
          _scheduleHideOsd();
        },
        onSelectSpeed: (v) => _setPlaybackSpeed(v),
        onToggleFitCrop: _toggleFitCrop,
        onBrightnessChanged: _onBrightnessGestureChanged,
        onVolumeChanged: _setVolumeLevel,
        onToggleMute: _toggleMute,
        onSelectAudioTrack: (t) {
          _userChangedAudioTrack = true; _media3InitialTrackApplier?.markUserAudioChanged();
          _update(() => _activeTrack = _activeTrack.copyWith(audio: t));
          _saveTrackPreferences(); unawaited(_backendSelectAudioTrack(t));
        },
        onSelectSubtitleTrack: (t) {
          unawaited(_selectSubtitleTrack(t));
        },
        onSeekChapter: (pos) {
          unawaited(_backendSeek(pos));
          _syncPlay.sendSeek(pos, playing: _playing);
          _syncPlatformMediaSession(force: true, overridePosition: pos);
        },
        onSelectEpisode: _queue != null
            ? (idx) => unawaited(_playQueuedEpisode(idx))
            : null,
        onPreviousEpisode: hasPrev ? _zapPrevious : null,
        onNextEpisode: hasNext ? _zapNext : null,
        onVideoEqChanged: _onVideoEqChanged,
        onOpenEngineSettings: () =>
            _openUnifiedCinemaDrawer(PlayerDrawerTab.playback),
        onToggleStatsHud: _toggleStatsHud,
        onRequestTrickplayFrame: _trickplayLoader,
      ),
    );
  }

  Future<void> _refreshLiveTelemetryOnce() async {
    if (_teardown.isDisposed || !mounted || _isMedia3Active) return;
    final snapshot = await MpvEngineConfigurator.queryTelemetry(_player);
    if (_teardown.isDisposed || !mounted || _isMedia3Active) return;
    _telemetryVN.value = snapshot;
    _handleHwdecObservation(snapshot.hwdecCurrent, videoReady: (_videoWidth ?? 0) > 0);
  }

  Future<void> _refreshStartupFormatBadges() async {
    if (_teardown.isDisposed || !mounted || _isMedia3Active) return;
    final snapshot = await MpvEngineConfigurator.queryTelemetry(_player);
    if (_teardown.isDisposed || !mounted || _isMedia3Active) return;
    _telemetryVN.value = snapshot;
    _handleHwdecObservation(snapshot.hwdecCurrent, videoReady: (_videoWidth ?? 0) > 0);
    final badges = detectPlayerMediaFormatBadges(
      telemetry: snapshot,
      videoParams: _videoParams,
      activeTrack: _activeTrack,
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
      mediaTitle: widget.target.title,
      dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
    );
    if (badges.isEmpty) return;
    _startupBadgesVN.value = badges;
    _startupBadgesVisibleVN.value = true;
    _badgeHideTimer?.cancel();
    _badgeHideTimer = Timer(const Duration(milliseconds: 3600), () {
      if (mounted && !_teardown.isDisposed) {
        _startupBadgesVisibleVN.value = false;
      }
    });
  }

  void _resetPlaybackSpeed() => _setPlaybackSpeed(1.0, showFeedback: true);

  void _adjustSubDelayBy(double deltaSec) {
    final next = (((_subDelaySec + deltaSec) * 100).round() / 100.0)
        .clamp(-10.0, 10.0)
        .toDouble();
    _setSubDelaySec(next);
    final ms = (next * 1000).round();
    _showTransient(FiraTransientFeedback(
      icon: Icons.subtitles_rounded,
      label: 'Sub ${ms >= 0 ? '+' : ''}${ms}ms',
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }

  void _cycleAudioTrack() {
    final list = _tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    if (list.isEmpty) return;
    final curIdx = list.indexWhere((t) => t.id == _activeTrack.audio.id);
    final next = list[(curIdx + 1) % list.length];
    _userChangedAudioTrack = true; _media3InitialTrackApplier?.markUserAudioChanged();
    _update(() => _activeTrack = _activeTrack.copyWith(audio: next));
    _saveTrackPreferences();
    unawaited(
      _backendSelectAudioTrack(next).then(
        (_) => Future<void>.delayed(
          const Duration(milliseconds: 250),
          _refreshStartupFormatBadges,
        ),
      ),
    );
    _showTransient(FiraTransientFeedback(
      icon: Icons.audiotrack_rounded,
      label: next.title ?? next.language ?? 'Audio #${next.id}',
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }
}
