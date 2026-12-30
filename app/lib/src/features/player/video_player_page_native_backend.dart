// Dual-kernel playback bridge for VideoPlayerPage:
// Routes core playback actions through [PlaybackBackendCoordinator] and
// coordinates live kernel handoffs (`Media3` <-> `androidMpvHdr10` <->
// `pcNativeHdrMpv` <-> `libmpvTexture`) with strict session generation guards
// and explicit Media3 lifecycle/first-frame readiness (Reviews #2, #5, Stage 2).

part of 'video_player_page.dart';

extension _VideoPlayerNativeBackend on _VideoPlayerPageState {
  bool get _isMedia3Active =>
      _activeKernel == FiraActivePlaybackKernel.androidMedia3 &&
      _androidMedia3 != null;

  bool get _isPcNativeHdrActive =>
      _activeKernel == FiraActivePlaybackKernel.pcNativeHdrMpv &&
      (_pcNativeHdr?.isAttached ?? false);

  bool get _usesTransparentNativeSurface => _usesNativeUnderlay;

  /// Selects a subtitle track on the active backend, returning a structured
  /// [TrackSelectionResult]. When selecting ASS/SSA or PGS/VobSub triggers a
  /// live handoff from Media3 to `libmpvTexture`, sets `triggeredKernelSwitch`.
  Future<TrackSelectionResult> _backendSelectSubtitleTrack(
    SubtitleTrack track, {
    StableTrackIdentity? identity,
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
  }) async {
    if (_teardown.isDisposed) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Player disposed',
        generation: _sessionController.generation,
      );
    }
    if (_isMedia3Active) {
      final fallbackReason =
          AndroidMedia3Engine.libmpvFallbackReasonForSubtitle(track);
      final mode = ref.read(playerEngineSettingsProvider).playbackBackendMode;
      if (fallbackReason != null && mode == FiraPlaybackBackendMode.auto) {
        await _switchPlaybackKernelLive(
          FiraActivePlaybackKernel.libmpvTexture,
          reason: fallbackReason,
          pendingSubtitleTrack: track,
        );
        return TrackSelectionResult.unsupported(
          trackId: track.id,
          requestedTrackId: track.id,
          reason: fallbackReason,
          generation: _sessionController.generation,
          triggeredKernelSwitch: true,
        );
      }
      return _backendCoordinator.selectSubtitle(track, identity: identity);
    }
    return _backendCoordinator.selectSubtitle(
      track,
      identity: identity,
      subtitleStyle: subtitleStyle,
      renderDecision: renderDecision,
    );
  }

  /// Prepares the selected playback kernel right before opening media.
  /// Returns `true` if Android Media3 started playback directly (skipping `libmpv` open).
  Future<bool> _preparePlaybackKernelForOpen(
    PlayerEngineSettings engineSettings,
    SubtitleStyleConfig subtitleStyle, {
    int? sessionGen,
  }) async {
    final gen = sessionGen ?? _sessionController.generation;
    bool isStale() =>
        _teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(gen);
    final doviCap = await _ensureDoviBuildCapability();
    if (isStale()) return false;
    final decision =
        await FiraPlaybackBackendResolver.resolveInitialKernelDecisionAsync(
          mode: engineSettings.playbackBackendMode,
          isAndroid: !kIsWeb && Platform.isAndroid,
          isDesktop: PcNativeHdrSurfaceController.isDesktopPlatform,
          title: widget.target.title,
          uri: widget.target.uri,
          container: widget.target.container,
          opticalDisc: widget.opticalDisc,
          externalSubtitles: _mergedExternalSubtitles,
          dolbyVisionProfile: widget.target.dolbyVisionProfile,
          dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
          autoWindowsHdr: engineSettings.autoWindowsHdr,
          doviBuildCapability: doviCap,
        );
    if (isStale()) return false;
    _recordDoviRoutingDecision(decision, sessionGen: gen);
    if (decision.blockedByMissingLibdoviCapability ||
        decision.isExperimentalCompatibilityAttempt) {
      unawaited(
        AppDiagnosticLog.instance.info(
          'Player',
          'DoVi routing decision: kernel=${decision.kernel.name}, '
              'confidence=${decision.doviP5Confidence.name}, '
              'tier=${decision.mitigationTier.diagnosticTag}, '
              'experimental=${decision.isExperimentalCompatibilityAttempt}, '
              'blockedMissingLibdovi=${decision.blockedByMissingLibdoviCapability} '
              '(${decision.reason})',
        ),
      );
    }
    var desired = decision.kernel;
    final isWinAutoHdr =
        !kIsWeb && Platform.isWindows && engineSettings.autoWindowsHdr;
    final targetLooksWinHdr =
        (widget.target.dolbyVisionProfile != null &&
            widget.target.dolbyVisionProfile! > 0) ||
        FiraPlaybackBackendResolver.targetLooksHdrOrDolbyVision(
          title: widget.target.title,
          uri: widget.target.uri,
          container: widget.target.container,
        );
    if (isWinAutoHdr && targetLooksWinHdr) {
      final hdrActive = await _triggerWinAutoHdr(
        engineSettings,
        trigger: 'hint',
        sessionGen: gen,
      );
      if (isStale()) return false;
      if (!hdrActive &&
          desired == FiraActivePlaybackKernel.pcNativeHdrMpv &&
          engineSettings.playbackBackendMode == FiraPlaybackBackendMode.auto) {
        desired = FiraActivePlaybackKernel.libmpvTexture;
      }
    }
    if (desired == FiraActivePlaybackKernel.androidMedia3) {
      final resumeStart = widget.startFromBeginning
          ? Duration.zero
          : Duration(
              milliseconds: widget.target.resumePositionMs.clamp(0, 1 << 40),
            );
      final started = await _tryStartAndroidMedia3(
        sessionGen: gen,
        engineSettings: engineSettings,
        subtitleStyle: subtitleStyle,
        startPosition: resumeStart,
        autoPlay: widget.autoPlay,
      );
      if (started && !isStale()) {
        unawaited(_startPlatformMediaSession(engineSettings));
        unawaited(_loadSeriesSkipPreferences(sessionGen: gen));
        unawaited(_loadPersistedIntros(sessionGen: gen));
        unawaited(_loadMedia3ChaptersAndSegments(sessionGen: gen));
        unawaited(_onV042MediaOpened(isMedia3: true, sessionGen: gen));
        return true;
      }
    }
    if (desired == FiraActivePlaybackKernel.androidMpvHdr10) {
      if (_controller != null) {
        final ok = await _recreateLibmpvPlayerForKernelSwitch(
          engineSettings,
          attachTextureController: false,
        );
        if (!ok || isStale()) return false;
      }
      final attached = await _startAndroidMpvHdr10Surface(engineSettings);
      if (attached) {
        _libmpvBackend.kernel = FiraActivePlaybackKernel.androidMpvHdr10;
        _backendCoordinator.attachBackend(
          _libmpvBackend,
          sessionGeneration: gen,
        );
        return false;
      }
      _ensureTextureVideoController(engineSettings);
    } else if (desired == FiraActivePlaybackKernel.pcNativeHdrMpv) {
      final isRenderApiPlatform = !kIsWeb && !Platform.isWindows;
      if (isRenderApiPlatform && _controller != null) {
        final ok = await _recreateLibmpvPlayerForKernelSwitch(
          engineSettings,
          attachTextureController: false,
        );
        if (!ok || isStale()) return false;
      }
      final attached = await _tryStartPcNativeHdrSurface(engineSettings);
      if (attached) {
        _libmpvBackend.kernel = FiraActivePlaybackKernel.pcNativeHdrMpv;
        _backendCoordinator.attachBackend(
          _libmpvBackend,
          sessionGeneration: gen,
        );
      } else if (!isStale()) {
        _ensureTextureVideoController(engineSettings);
      }
    } else {
      _ensureTextureVideoController(engineSettings);
    }
    if (isWinAutoHdr) {
      _scheduleWinAutoHdrProbe(engineSettings, sessionGen: gen);
    }
    return false;
  }

  /// Starts playback on Android's native Media3 / ExoPlayer (`SurfaceView` hardware
  /// `video/dolby-vision` + 10-bit HDR10/HLG). Note: `openWithResult` returning
  /// `accepted == true` only transitions to `opening`; readiness is tracked via
  /// `lifecycleStateStream` (`firstFrame` / `playing` / `failed`).
  Future<bool> _tryStartAndroidMedia3({
    required int sessionGen,
    required PlayerEngineSettings engineSettings,
    required SubtitleStyleConfig subtitleStyle,
    required Duration startPosition,
    required bool autoPlay,
    FiraKernelHandoffPlan? handoffPlan,
    TrackHandoffSnapshot? trackHandoff,
  }) async {
    bool isStale() =>
        _teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(sessionGen);
    if (isStale()) return false;
    await _disposeAndroidMedia3Only();
    final m3 = AndroidMedia3Engine();
    final ok = await m3.initialize(
      audioPassthroughMode: engineSettings.effectiveAudioPassthroughMode,
    );
    if (!ok || isStale()) {
      await m3.dispose();
      return false;
    }

    _androidMedia3 = m3;
    final media3Backend = Media3PlaybackBackend(
      engine: m3,
      ownsEngineLifecycle: false,
    );
    _media3Backend = media3Backend;
    _backendCoordinator.attachBackend(
      media3Backend,
      sessionGeneration: sessionGen,
    );
    _attachMedia3Listeners(m3, sessionGen: sessionGen);
    _update(() => _activeKernel = FiraActivePlaybackKernel.androidMedia3);

    await media3Backend.applySubtitleStyle(subtitleStyle);
    await media3Backend.setVideoTransform(
      PlaybackVideoTransformPolicy(
        aspectRatio: engineSettings.aspectRatio,
        boxFit: engineSettings.aspectRatio == FiraAspectRatioPreset.auto
            ? _videoFit
            : null,
        zoom: (_videoZoom - 1.0).abs() > 0.01 ? _videoZoom : null,
      ),
    );
    if ((_speed - 1.0).abs() > 0.01) await media3Backend.setRate(_speed);
    if ((_volume - 100.0).abs() > 0.5) await media3Backend.setVolume(_volume);
    await media3Backend.setAudioPolicy(
      PlaybackAudioPolicy(
        enhance: (_audioEnhance.hasFilters || _audioEnhance.clampedGain > 100.5)
            ? _audioEnhance
            : null,
        audioDelaySec: _audioDelaySec.abs() > 0.001 ? _audioDelaySec : null,
        subDelaySec: _subDelaySec.abs() > 0.001 ? _subDelaySec : null,
        pitchCorrection: engineSettings.audioPitchCorrection,
      ),
    );

    final allowInsecureTls = await AndroidMedia3Engine.resolveAllowInsecureTls(
      core: _core,
      uri: _activeStreamUri,
      directSourceId: _directMediaRef?.sourceId,
    );
    if (isStale()) {
      await _disposeAndroidMedia3Only();
      return false;
    }

    final appLocale = mounted
        ? Localizations.maybeLocaleOf(context)?.toLanguageTag()
        : null;
    final effectiveInitialAudio = handoffPlan != null
        ? handoffPlan.media3InitialAudioIndex
        : (_userChangedAudioTrack ? null : widget.initialAudioIndex);
    final effectiveInitialSub = handoffPlan != null
        ? handoffPlan.media3InitialSubtitleIndex
        : (_userChangedSubtitleTrack ? null : widget.initialSubtitleIndex);
    _trackController.configureMedia3InitialApplier(
      initialAudioIndex: effectiveInitialAudio,
      initialSubtitleIndex: effectiveInitialSub,
    );
    final initialSelectedExternalSubUri =
        handoffPlan != null && handoffPlan.subtitleExplicitlyOff
            ? null
            : (handoffPlan?.media3ExternalSubUri ??
                (() {
                  final autoMountCandidate = selectAutoMountSubtitleCandidate(
                    downloadedSubtitles: _downloadedSubs,
                    sidecarsAndTargetSubtitles: _sidecarSubs,
                    engineSettings: engineSettings,
                    initialSubtitleIndex: effectiveInitialSub,
                    appLocale: appLocale,
                  );
                  return (autoMountCandidate != null && autoMountCandidate.uri)
                      ? autoMountCandidate.id
                      : null;
                })());

    final openResult = await m3.openWithResult(
      uri: _activeStreamUri,
      httpHeaders: _activeHttpHeaders,
      start: startPosition,
      autoPlay: autoPlay,
      externalSubtitles: _mergedExternalSubtitles,
      cacheEnabled: engineSettings.diskCacheEnabled,
      cacheMaxBytes: engineSettings.diskCacheMaxGb * 1024 * 1024 * 1024,
      allowInsecureTls: allowInsecureTls,
      audioPassthroughMode: engineSettings.effectiveAudioPassthroughMode,
      selectedExternalSubUri: initialSelectedExternalSubUri,
      initialAudioIndex: effectiveInitialAudio,
      initialSubtitleIndex: initialSelectedExternalSubUri != null
          ? null
          : effectiveInitialSub,
      initialAudioIdentity: trackHandoff?.audioIdentity,
      initialSubtitleIdentity:
          initialSelectedExternalSubUri != null ? null : trackHandoff?.subtitleIdentity,
    );
    if (!openResult.accepted || isStale()) {
      await _disposeAndroidMedia3Only();
      return false;
    }
    _sessionController.updateLifecycle(
      sessionGen,
      openResult.state,
      backendGeneration: openResult.generation,
    );
    unawaited(
      AppDiagnosticLog.instance.info(
        'Player',
        'Android Media3 opening (state=${openResult.state.wireValue}, gen=${openResult.generation}, start=${startPosition.inMilliseconds}ms)',
      ),
    );
    return true;
  }

  void _attachMedia3Listeners(
    AndroidMedia3Engine m3, {
    required int sessionGen,
  }) {
    _cancelMedia3Subs();
    bool isStale() =>
        _teardown.isDisposed ||
        !identical(_androidMedia3, m3) ||
        !_isMedia3Active ||
        !_sessionController.isCurrentGeneration(sessionGen);
    _media3Subs.addAll([
      m3.positionStream.listen((pos) {
        if (!isStale()) _onPositionUpdate(pos);
      }),
      m3.durationStream.listen((v) {
        if (isStale()) return;
        _durationVN.value = v;
        _syncPlatformMediaSession(force: true, duration: v);
        if (_chapters.isNotEmpty ||
            _persistedIntros.isNotEmpty ||
            _seriesSkipPref.hasCustomWindow) {
          _syncSkipSegmentsIfChanged(v);
        }
      }),
      m3.bufferStream.listen((v) {
        if (!isStale()) _bufferVN.value = v;
      }),
      m3.playingStream.listen((v) {
        if (isStale()) return;
        final wasPlaying = _playing; _playing = v; _playingVN.value = v;
        if (v && !wasPlaying && _osdVisibleVN.value) _scheduleHideOsd();
        if (v && !_switchingKernel) _desiredPlaying = true;
        if (v && _playbackEndedVN.value) {
          _playbackEndedVN.value = false;
        }
        FiraWakelock.setKeepScreenOn(v);
        _syncAndroidAutoPip();
        _syncPlatformMediaSession(force: true);
        _maybeReportDirectLiveProgress(force: true);
        if (_androidPip.isInPipMode.value) {
          unawaited(_androidPip.updatePlaybackState(
            playing: v,
            aspectWidth: _videoWidth,
            aspectHeight: _videoHeight,
            sourceRectHint: _computeVideoSourceRectPhysicalPx(),
          ));
        }
      }),
      m3.playWhenReadyStream.listen((pwr) {
        if (!isStale() && !_switchingKernel) _desiredPlaying = pwr;
      }),
      m3.bufferingStream.listen((v) {
        if (!isStale()) _onResilienceBufferingChanged(v, isMedia3: true);
      }),
      m3.completedStream.listen((done) {
        if (done &&
            mounted &&
            !isStale() &&
            !_switchingKernel &&
            !_switchingEpisode &&
            !_handingOffToReplacement &&
            !_playbackEndedVN.value &&
            !_sleepTimer.handleEpisodeCompleted()) {
          _handlePlaybackCompleted();
        }
      }),
      m3.widthStream.listen((v) {
        if (isStale()) return;
        _update(() => _videoWidth = v);
        if (v != null && v > 0) {
          _syncAndroidAutoPip();
          if (_androidPip.isInPipMode.value) {
            unawaited(_androidPip.updatePlaybackState(
              playing: _playing,
              aspectWidth: _videoWidth,
              aspectHeight: _videoHeight,
              sourceRectHint: _computeVideoSourceRectPhysicalPx(),
            ));
          }
          if (!_startupBadgeShown) {
            _startupBadgeShown = true;
            unawaited(
              Future<void>.delayed(
                const Duration(milliseconds: 500),
                () => _maybeApplyAutoFrameRate(sessionGen: sessionGen),
              ),
            );
          }
        }
      }),
      m3.heightStream.listen((v) {
        if (isStale()) return;
        _update(() => _videoHeight = v);
        if (v != null && v > 0) {
          _syncAndroidAutoPip();
          if (_androidPip.isInPipMode.value) {
            unawaited(_androidPip.updatePlaybackState(
              playing: _playing,
              aspectWidth: _videoWidth,
              aspectHeight: _videoHeight,
              sourceRectHint: _computeVideoSourceRectPhysicalPx(),
            ));
          }
        }
      }),
      m3.tracksStream.listen((v) {
        if (isStale()) return;
        _update(() => _tracks = v);
        final pending =
            _trackController.media3InitialTrackApplier?.resolvePendingForTracks(v);
        if (pending?.audio != null) {
          unawaited(_selectAudioTrack(pending!.audio!, persistPref: false));
        }
        if (pending?.subtitle != null) {
          unawaited(_selectSubtitleTrack(pending!.subtitle!, persistPref: false));
        }
      }),
      m3.activeTrackStream.listen((v) {
        if (!isStale()) _update(() => _activeTrack = v);
      }),
      m3.telemetryStream.listen((snap) {
        if (isStale() || !mounted) return;
        _telemetryVN.value = snap;
        if (_startupBadgesVN.value.isEmpty) {
          final badges = _detectCurrentMediaFormatBadges(snap);
          if (badges.isNotEmpty) {
            _startupBadgesVN.value = badges;
            _startupBadgesVisibleVN.value = true;
            _badgeHideTimer?.cancel();
            _badgeHideTimer = Timer(const Duration(milliseconds: 3600), () {
              if (mounted && !_teardown.isDisposed) {
                _startupBadgesVisibleVN.value = false;
              }
            });
          }
        }
      }),
      m3.chaptersStream.listen((chapters) {
        if (isStale() || !mounted || chapters.isEmpty) return;
        if (_chapters.isEmpty) {
          _update(() {
            _chapters = chapters;
            _skipSegments = _computeSkipSegments();
          });
        }
      }),
      m3.errorStream.listen((msg) {
        if (isStale() ||
            !mounted ||
            _switchingKernel ||
            _switchingEpisode ||
            _handingOffToReplacement) {
          return;
        }
        // If lifecycleState already triggered fallback, avoid duplicate handoff.
        if (_sessionController.session.backend.lifecycleState ==
            PlaybackBackendLifecycleState.failed) {
          return;
        }
        unawaited(
          AppDiagnosticLog.instance.warn(
            'Player',
            'Media3 error ($msg) — automatically falling back to libmpv',
          ),
        );
        unawaited(
          _switchPlaybackKernelLive(
            FiraActivePlaybackKernel.libmpvTexture,
            reason: 'libmpv fallback',
          ),
        );
      }),
    ]);
  }

  /// Seamlessly switches playback kernel live at the exact current timestamp
  /// with monotonic generation guards and [StableTrackIdentity] preservation.
  Future<void> _switchPlaybackKernelLive(
    FiraActivePlaybackKernel nextKernel, {
    String? reason,
    SubtitleTrack? pendingSubtitleTrack,
    FiraPlaybackRoutingDecision? routingDecision,
  }) async {
    if (_teardown.isDisposed ||
        !mounted ||
        nextKernel == _activeKernel ||
        _switchingKernel) {
      return;
    }
    final previousKernel = _activeKernel;
    final resumePos = _positionVN.value;
    final desiredBeforeSwitch = _isMedia3Active
        ? (_androidMedia3?.playWhenReady ?? _desiredPlaying)
        : _desiredPlaying;
    final shouldResumePlayback = resolveBackendSwitchAutoPlay(
      isPlaying: _playing,
      isBuffering: _bufferingVN.value,
      desiredPlaying: desiredBeforeSwitch,
    );
    final handoffPlan = FiraKernelHandoffPlan.capture(
      isPlaying: _playing,
      isBuffering: _bufferingVN.value,
      desiredPlaying: desiredBeforeSwitch,
      activeTrack: _activeTrack,
      availableTracks: _tracks,
      userChangedAudio: _userChangedAudioTrack,
      userChangedSubtitle: _userChangedSubtitleTrack,
      explicitPendingSubtitle: pendingSubtitleTrack,
      fallbackInitialAudioIndex: widget.initialAudioIndex,
      fallbackInitialSubtitleIndex: widget.initialSubtitleIndex,
    );
    final trackHandoff = _trackController.captureHandoffIdentities(
      activeTrack: _activeTrack,
      availableTracks: _tracks,
      knownIdentities: _androidMedia3?.trackIdentitiesById,
      explicitPendingSubtitle: pendingSubtitleTrack,
      activeExternalSubUri:
          _androidMedia3?.externalSubtitleUriForTrack(_activeTrack.subtitle),
      subtitleExplicitlyOff: handoffPlan.subtitleExplicitlyOff,
    );
    final gen = _sessionController.beginKernelSwitch(
      targetKernel: nextKernel,
      reason: reason ?? 'kernel_${nextKernel.name}',
      routingDecision: routingDecision,
    );
    if (routingDecision?.doviBuildCapability != null) {
      _hdrSurfaces.doviBuildCapability = routingDecision!.doviBuildCapability;
    }
    bool isStale() =>
        _teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(gen);
    _resetPlaybackRecoveryState();
    try {
      _resetTrackRestoreState();
      _desiredPlaying = shouldResumePlayback;
      final baseSettings = ref.read(playerEngineSettingsProvider);
      final engineSettings =
          await PlayerEngineSettings.resolveWithDiskCacheSettings(
            _core,
            baseSettings,
          );
      if (isStale()) return;
      final subtitleStyle = ref.read(subtitleStyleConfigProvider);
      final appLocale = mounted
          ? Localizations.maybeLocaleOf(context)?.toLanguageTag()
          : null;

      if (nextKernel == FiraActivePlaybackKernel.androidMedia3) {
        await _disposeAndroidMpvHdrOnly();
        try {
          await _player.pause();
          await _player.stop();
        } catch (_) {}
        if (isStale()) return;
        final ok = await _tryStartAndroidMedia3(
          sessionGen: gen,
          engineSettings: engineSettings,
          subtitleStyle: subtitleStyle,
          startPosition: resumePos,
          autoPlay: shouldResumePlayback,
          handoffPlan: handoffPlan,
          trackHandoff: trackHandoff,
        );
        if (ok && !isStale()) {
          unawaited(_onV042MediaOpened(isMedia3: true, sessionGen: gen));
          _showTransient(
            FiraTransientFeedback(
              icon: Icons.hd_rounded,
              label: reason ?? 'Media3 · True HDR / DV',
              accentColor: FiraPalette.darkFlameGold,
            ),
          );
          return;
        }
        if (isStale()) return;
        nextKernel = FiraActivePlaybackKernel.libmpvTexture;
      }

      if (nextKernel == FiraActivePlaybackKernel.androidMpvHdr10) {
        final ok = await _switchToAndroidMpvHdr10Live(
          sessionGen: gen,
          resumePos: resumePos, shouldResumePlayback: shouldResumePlayback,
          engineSettings: engineSettings, subtitleStyle: subtitleStyle,
          handoffPlan: handoffPlan, trackHandoff: trackHandoff,
          appLocale: appLocale, reason: reason,
        );
        if (ok || isStale()) return;
        nextKernel = FiraActivePlaybackKernel.libmpvTexture;
      }

      if (nextKernel == FiraActivePlaybackKernel.pcNativeHdrMpv) {
        if (!kIsWeb && !Platform.isWindows) {
          final ok = await _switchToPcNativeHdrRenderApiLive(
            sessionGen: gen,
            resumePos: resumePos,
            shouldResumePlayback: shouldResumePlayback,
            engineSettings: engineSettings,
            subtitleStyle: subtitleStyle,
            handoffPlan: handoffPlan,
            trackHandoff: trackHandoff,
            appLocale: appLocale,
            reason: reason,
          );
          if (ok || isStale()) return;
          nextKernel = FiraActivePlaybackKernel.libmpvTexture;
        } else {
          if (!kIsWeb &&
              Platform.isWindows &&
              engineSettings.autoWindowsHdr &&
              (_hasLiveOrTargetHdrHint ||
                  (await PcNativeHdrSurfaceController.probeVideoHdrSignal(
                        _player,
                        gammaHint: _videoParams.gamma,
                        colorMatrixHint: _videoParams.colormatrix,
                      ) ??
                      false))) {
            await _triggerWinAutoHdr(
              engineSettings,
              trigger: 'switch',
              sessionGen: gen,
            );
            if (isStale()) return;
          }
          final ok = await _tryStartPcNativeHdrSurface(engineSettings);
          if (isStale()) return;
          if (!ok) {
            _hdrSurfaces.pcNativeHdrFallbackAttempted = true;
            await _restoreTextureVideoOutput(
              engineSettings,
              forceRestoreVo: true,
            );
            return;
          }
          _libmpvBackend.kernel = FiraActivePlaybackKernel.pcNativeHdrMpv;
          _backendCoordinator.attachBackend(
            _libmpvBackend,
            sessionGeneration: gen,
          );
          _telemetryVN.value = _decorateLibmpvTelemetry(_telemetryVN.value);
          unawaited(_onV042MediaOpened(isMedia3: false, sessionGen: gen));
          _showTransient(
            FiraTransientFeedback(
              icon: Icons.hd_rounded,
              label: reason ?? 'gpu-next · True 10-bit HDR',
              accentColor: FiraPalette.darkFlameGold,
            ),
          );
          return;
        }
      }

      // Target is libmpvTexture (fallback from Media3/HDR10 or switch from PC Native HDR).
      final wasRenderApiPcHdr =
          previousKernel == FiraActivePlaybackKernel.pcNativeHdrMpv &&
          (_pcNativeHdr?.attachment?.isRenderApi ?? false);
      await _disposeNativeBackends();
      if (isStale()) return;
      if (previousKernel == FiraActivePlaybackKernel.androidMpvHdr10 ||
          wasRenderApiPcHdr) {
        final recreated = await _recreateLibmpvPlayerForKernelSwitch(
          engineSettings,
          attachTextureController: true,
        );
        if (!recreated || isStale()) return;
      } else {
        await _restoreTextureVideoOutput(
          engineSettings,
          forceRestoreVo:
              previousKernel == FiraActivePlaybackKernel.pcNativeHdrMpv,
        );
        _externalSubtitleRegistry.clearForMediaReopen();
      }
      if (isStale()) return;
      _libmpvBackend.kernel = FiraActivePlaybackKernel.libmpvTexture;
      _backendCoordinator.attachBackend(
        _libmpvBackend,
        sessionGeneration: gen,
      );
      _update(() => _activeKernel = FiraActivePlaybackKernel.libmpvTexture);

      final effectivePendingSub = handoffPlan.preservedSubtitleTrack;
      if (handoffPlan.overridesAutoTrackPreferences) {
        _trackController.setPendingPostSwitchIdentities(
          audio: trackHandoff.audioIdentity,
          subtitle: (effectivePendingSub != null && effectivePendingSub.uri)
              ? null
              : trackHandoff.subtitleIdentity,
          suppressAutoPreferenceRestore: true,
        );
      } else {
        _trackController.setPendingPostSwitchIdentities(
          audio: null,
          subtitle: null,
        );
      }

      await openPlayerMediaTarget(
        player: _player,
        target: _buildActiveResumeTarget(resumePos),
        engineSettings: engineSettings,
        autoPlay: shouldResumePlayback,
        isMounted: () => mounted && _sessionController.isCurrentGeneration(gen),
        isDisposed: () => _teardown.isDisposed,
        teardown: _teardown,
        httpHeaders: _activeHttpHeaders,
        opticalDisc: widget.opticalDisc,
        bluraySettings: ref.read(blurayMenuSettingsProvider),
        subtitleStyle: subtitleStyle,
        startFromBeginning: false,
        appLocale: appLocale,
        deferExternalSubtitleMount:
            handoffPlan.overridesAutoTrackPreferences || !_trackPrefApplied,
      );
      if (isStale()) return;
      unawaited(
        _reapplyLibmpvPlaybackStateAfterOpen(
          engineSettings,
          restoreDelaysAndVolume: true,
          sessionGen: gen,
        ),
      );
      unawaited(_onV042MediaOpened(isMedia3: false, sessionGen: gen));
      if (effectivePendingSub != null && effectivePendingSub.uri) {
        try {
          final decision = await _evaluateSubtitleRenderDecision(effectivePendingSub);
          if (isStale()) return;
          final mountedTrack = await mountSubtitleTrackOnPlayer(
            player: _player,
            track: effectivePendingSub,
            subtitleStyle: subtitleStyle,
            renderDecision: decision,
          );
          _externalSubtitleRegistry.markRegistered(
            effectivePendingSub.id,
            player: _player,
          );
          if (!isStale()) {
            _update(
              () => _activeTrack = _activeTrack.copyWith(subtitle: mountedTrack),
            );
            if (pendingSubtitleTrack != null && !decision.pgsUnsupportedWarning) {
              _saveTrackPreferences();
            }
          }
        } catch (_) {}
      }
      if (reason != null && !isStale()) {
        _showTransient(
          FiraTransientFeedback(
            icon: Icons.subtitles_rounded,
            label: reason,
            accentColor: FiraPalette.darkCinemaCyan,
          ),
        );
      }
    } finally {
      _sessionController.finishKernelSwitchLock(gen);
      final pendingFallback = _hdrSurfaces.pendingAndroidMpvHdrFallbackReason;
      _hdrSurfaces.pendingAndroidMpvHdrFallbackReason = null;
      final shouldVerify = _hdrSurfaces.pendingAndroidMpvHdrVerify;
      _hdrSurfaces.pendingAndroidMpvHdrVerify = false;
      if (pendingFallback != null &&
          !isStale() &&
          _activeKernel == FiraActivePlaybackKernel.androidMpvHdr10) {
        unawaited(
          _fallbackAndroidMpvHdr10ToTexture(
            reason: pendingFallback,
            sessionGen: gen,
          ),
        );
      } else if (shouldVerify && !isStale() && _isAndroidMpvHdrActive) {
        unawaited(_verifyAndroidMpvHdr10AfterOpen(sessionGen: gen));
      }
    }
  }

  Future<void> _restoreTextureVideoOutput(
    PlayerEngineSettings settings, {
    bool forceRestoreVo = false,
  }) async {
    final hadController = _controller != null;
    final ctrl = _ensureTextureVideoController(settings);
    final isAndroid = !kIsWeb && Platform.isAndroid;
    if (isAndroid) {
      try {
        await ctrl.platform.future;
      } catch (_) {}
      if (hadController || forceRestoreVo) {
        final platform = _player.platform;
        if (platform is NativePlayer) {
          try {
            await platform.setProperty('vid', 'auto');
          } catch (_) {}
        }
      }
      return;
    }
    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('wid', '0');
      } catch (_) {}
      if (hadController || forceRestoreVo) {
        try {
          await platform.setProperty('vo', 'libmpv');
        } catch (_) {}
        try {
          await platform.setProperty('vid', 'auto');
        } catch (_) {}
      }
    }
  }

  void _onDiscMenuActiveChanged(bool active) {
    if (_teardown.isDisposed || !mounted) return;
    _discMenuActiveProp = active;
    final wasInteractive = _discMenuInteractive;
    if (active) {
      _osdVisibleVN.value = false;
      if (!wasInteractive) _update(() => _discMenuInteractive = true);
    } else if (wasInteractive) {
      _maybeAutoExitDiscMenuOnDuration(_durationVN.value);
    }
  }

  void _maybeAutoExitDiscMenuOnDuration(Duration dur) {
    if (_teardown.isDisposed || !mounted || !_discMenuInteractive) return;
    final isBdj = (widget.opticalDisc?.hasBdjMenu ?? false) ||
        (widget.blurayMenu?.hasBdjMenu ?? false);
    if (!shouldAutoExitDiscMenu(
      discMenuActive: _discMenuActiveProp,
      isBdj: isBdj,
      discMenuPinned: _discMenuPinned,
      duration: dur,
    )) {
      _osdVisibleVN.value = false;
      return;
    }
    _update(() => _discMenuInteractive = false);
    final gen = _sessionController.generation;
    unawaited(_loadChaptersDelayed(sessionGen: gen));
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 500),
        () => _refreshStartupFormatBadges(sessionGen: gen),
      ),
    );
  }
}
