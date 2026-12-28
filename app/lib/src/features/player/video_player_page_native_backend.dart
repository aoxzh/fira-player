// Dual-kernel playback bridge for VideoPlayerPage:
// 1. Android native Media3 / ExoPlayer (`SurfaceView` hardware Dolby Vision & 10-bit HDR)
// 2. PC native `vo=gpu-next` 10-bit HDR surface (Windows D3D11 child HWND / macOS Metal EDR)
// 3. Classic `media_kit` `libmpv` Flutter texture (ASS subtitles, shaders, Blu-ray/DVD menus)

part of 'video_player_page.dart';

extension _VideoPlayerNativeBackend on _VideoPlayerPageState {
  bool get _isMedia3Active =>
      _activeKernel == FiraActivePlaybackKernel.androidMedia3 &&
      _androidMedia3 != null;

  bool get _isPcNativeHdrActive =>
      _activeKernel == FiraActivePlaybackKernel.pcNativeHdrMpv &&
      (_pcNativeHdr?.isAttached ?? false);

  bool get _usesTransparentNativeSurface =>
      _isMedia3Active || _isPcNativeHdrActive;

  Future<void> _backendPlay() async {
    _desiredPlaying = true;
    await (_isMedia3Active ? _androidMedia3!.play() : _player.play());
  }

  Future<void> _backendPause() async {
    _desiredPlaying = false;
    await (_isMedia3Active ? _androidMedia3!.pause() : _player.pause());
  }

  Future<void> _backendPlayOrPause() async {
    final shouldPause = _playing || (_bufferingVN.value && _desiredPlaying);
    _desiredPlaying = !shouldPause;
    if (_isMedia3Active) {
      await (shouldPause ? _androidMedia3!.pause() : _androidMedia3!.play());
    } else {
      await (shouldPause ? _player.pause() : _player.play());
    }
  }

  FiraPlaybackTarget _buildActiveResumeTarget(Duration pos) => FiraPlaybackTarget(
    itemId: widget.target.itemId, itemUid: widget.target.itemUid, title: widget.target.title,
    subtitle: widget.target.subtitle, uri: _activeStreamUri, viaProxy: widget.target.viaProxy,
    container: widget.target.container, sizeBytes: widget.target.sizeBytes,
    resumePositionMs: pos.inMilliseconds, durationMs: widget.target.durationMs,
    externalSubtitles: _mergedExternalSubtitles,
    profileId: widget.target.profileId, fileId: widget.target.fileId,
  );

  Future<bool> _reopenActiveStreamForQuality({
    required String uri,
    required Duration startPosition,
    required bool autoPlay,
    required PlayerEngineSettings engineSettings,
  }) async {
    if (_teardown.isDisposed || !mounted) return false;
    if (_isMedia3Active) {
      final allowInsecure = await AndroidMedia3Engine.resolveAllowInsecureTls(
        core: _core, uri: uri, directSourceId: _directMediaRef?.sourceId,
      );
      return _androidMedia3!.open(
        uri: uri, httpHeaders: widget.httpHeaders, start: startPosition, autoPlay: autoPlay,
        externalSubtitles: _mergedExternalSubtitles, cacheEnabled: engineSettings.diskCacheEnabled,
        cacheMaxBytes: engineSettings.diskCacheMaxGb * 1024 * 1024 * 1024,
        allowInsecureTls: allowInsecure, audioPassthroughMode: engineSettings.effectiveAudioPassthroughMode,
      );
    }
    await _player.open(Media(uri, httpHeaders: widget.httpHeaders, start: startPosition), play: autoPlay);
    return true;
  }

  Future<void> _backendSeek(Duration pos) async {
    _errorSelfHeal.notifySeekStarted();
    _v042.stallDowngradeGuard.notifySeek();
    _v042.stallCheckTimer?.cancel();
    if (_isMedia3Active) {
      await _androidMedia3!.seek(pos);
    } else {
      await _player.seek(pos);
    }
  }

  Future<void> _backendSetRate(double rate) async {
    if (_isMedia3Active) {
      await _androidMedia3!.setRate(rate);
    } else {
      await _player.setRate(rate);
    }
  }

  Future<void> _backendSetVolume(double vol) async {
    if (_isMedia3Active) {
      await _androidMedia3!.setVolume(vol);
      if (_androidMedia3!.lastAudioEnhance.nightModeDrc !=
              _audioEnhance.nightModeDrc ||
          _androidMedia3!.lastAudioEnhance.voiceBoost !=
              _audioEnhance.voiceBoost) {
        await _androidMedia3!.setAudioEnhance(_audioEnhance);
      }
    } else {
      await _player.setVolume(vol);
    }
  }

  void _backendSyncBoxFit(FiraVideoFit fit) {
    if (_isMedia3Active) {
      unawaited(_androidMedia3!.setBoxFit(fit));
    }
  }

  Future<void> _backendSetZoom(double scale) async {
    if (_isMedia3Active) {
      await _androidMedia3!.setVideoZoom(scale);
    } else {
      await MpvEngineConfigurator.setVideoZoom(_player, scale);
    }
  }

  Future<void> _backendSelectAudioTrack(AudioTrack track) async {
    if (_isMedia3Active) {
      await _androidMedia3!.selectAudioTrack(track);
    } else {
      await _player.setAudioTrack(track);
    }
  }

  void _backendApplySubtitleStyle(SubtitleStyleConfig style) {
    if (_isMedia3Active) {
      unawaited(
        _androidMedia3!.applySubtitleStyle(
          style,
          hdrBrightness: style.luminance,
        ),
      );
    }
  }

  Future<void> _backendSyncAspectRatio(FiraAspectRatioPreset preset) async {
    if (!_isMedia3Active) return;
    await _androidMedia3!.setAspectRatio(preset);
    if (preset == FiraAspectRatioPreset.auto && _isMedia3Active) {
      await _androidMedia3!.setBoxFit(_videoFit);
    }
    if (_isMedia3Active) {
      final settings = ref.read(playerEngineSettingsProvider);
      await _androidMedia3!.setAudioPassthroughMode(
        settings.effectiveAudioPassthroughMode,
      );
      await _androidMedia3!.setAudioEnhance(_audioEnhance);
      await _androidMedia3!.setAudioDelayMs((_audioDelaySec * 1000).round());
      await _androidMedia3!.setSubtitleDelayMs((_subDelaySec * 1000).round());
    }
  }

  /// Selects a subtitle track on the active backend.
  /// Returns `true` if selecting an ASS/SSA or PGS/VobSub track triggered a live
  /// kernel switch from Media3 to `libmpvTexture` (so callers do not persist stale Media3 IDs).
  Future<bool> _backendSelectSubtitleTrack(SubtitleTrack track) async {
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
        return true;
      }
      await _androidMedia3!.selectSubtitleTrack(track);
      return false;
    } else {
      await _player.setSubtitleTrack(track);
      return false;
    }
  }

  /// Synchronously initializes `media_kit` texture controller only when the
  /// initial kernel is `libmpvTexture` (avoids premature `vo=libmpv` binding
  /// when PC Native HDR `gpu-next` or Android Media3 takes ownership).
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
    );
    if (initial == FiraActivePlaybackKernel.libmpvTexture) {
      _ensureTextureVideoController(settings);
    }
  }

  /// Prepares the selected playback kernel right before opening media.
  /// Returns `true` if Android Media3 started playback directly (skipping `libmpv` open).
  Future<bool> _preparePlaybackKernelForOpen(
    PlayerEngineSettings engineSettings,
    SubtitleStyleConfig subtitleStyle,
  ) async {
    final desired = await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
      mode: engineSettings.playbackBackendMode,
      isAndroid: !kIsWeb && Platform.isAndroid,
      isDesktop: PcNativeHdrSurfaceController.isDesktopPlatform,
      title: widget.target.title,
      uri: widget.target.uri,
      container: widget.target.container,
      opticalDisc: widget.opticalDisc,
      externalSubtitles: _mergedExternalSubtitles,
    );
    if (_teardown.isDisposed || !mounted) return false;
    if (desired == FiraActivePlaybackKernel.androidMedia3) {
      final resumeStart = widget.startFromBeginning
          ? Duration.zero
          : Duration(
              milliseconds: widget.target.resumePositionMs.clamp(0, 1 << 40),
            );
      final started = await _tryStartAndroidMedia3(
        engineSettings: engineSettings,
        subtitleStyle: subtitleStyle,
        startPosition: resumeStart,
        autoPlay: widget.autoPlay,
      );
      if (started && mounted && !_teardown.isDisposed) {
        _startPlatformMediaSession(engineSettings);
        unawaited(_loadSeriesSkipPreferences());
        unawaited(_loadPersistedIntros());
        unawaited(_loadMedia3ChaptersAndSegments());
        unawaited(_onV042MediaOpened(isMedia3: true));
        return true;
      }
    }
    if (desired == FiraActivePlaybackKernel.pcNativeHdrMpv) {
      final attached = await _tryStartPcNativeHdrSurface(engineSettings);
      if (!attached) {
        _ensureTextureVideoController(engineSettings);
      }
    } else {
      _ensureTextureVideoController(engineSettings);
    }
    return false;
  }

  /// Ensures `media_kit`'s `VideoController` exists for texture rendering.
  VideoController _ensureTextureVideoController(PlayerEngineSettings settings) {
    ensureMediaKitInitialized();
    return _controller ??= VideoController(
      _player,
      configuration: MpvEngineConfigurator.createVideoControllerConfiguration(
        settings,
      ),
    );
  }

  /// Restores Flutter texture rendering when switching back to `libmpvTexture`
  /// from `pcNativeHdrMpv` or `androidMedia3`.
  ///
  /// On Android, `AndroidVideoController` owns `--wid` (JNI Surface GlobalRef) and `vo`;
  /// NEVER clobber `wid='0'` on Android or libmpv will render a permanent black screen!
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

  /// Attempts to attach the PC native `vo=gpu-next` 10-bit HDR child surface.
  /// Returns `true` when successfully bound to `_player`; `false` falls back cleanly
  /// to `media_kit`'s standard texture `VideoController`.
  Future<bool> _tryStartPcNativeHdrSurface(PlayerEngineSettings settings) async {
    if (!PcNativeHdrSurfaceController.isDesktopPlatform || _teardown.isDisposed) {
      return false;
    }
    final ctrl = _pcNativeHdr ?? PcNativeHdrSurfaceController();
    _pcNativeHdr = ctrl;
    final att = await ctrl.attach(
      hdrEnabled: settings.hdrToneMapping != FiraHdrToneMapping.reinhard,
    );
    if (att == null || _teardown.isDisposed || !mounted) {
      if (att != null) {
        await ctrl.detachFromPlayer(_player);
      }
      _pcNativeHdr = null;
      return false;
    }
    final bound = await ctrl.bindToPlayer(_player, settings: settings);
    if (!bound || _teardown.isDisposed || !mounted) {
      await ctrl.detachFromPlayer(_player);
      _pcNativeHdr = null;
      return false;
    }
    _update(() => _activeKernel = FiraActivePlaybackKernel.pcNativeHdrMpv);
    unawaited(
      AppDiagnosticLog.instance.info(
        'Player',
        'PC Native HDR vo=gpu-next attached (${att.backend}, hdrActive=${att.hdrDisplayActive}, maxNits=${att.maxLuminanceNits.toStringAsFixed(0)})',
      ),
    );
    return true;
  }

  /// Starts playback on Android's native Media3 / ExoPlayer (`SurfaceView` hardware
  /// `video/dolby-vision` + 10-bit HDR10/HLG). Returns `false` if unavailable so caller
  /// falls back seamlessly to `libmpv`.
  Future<bool> _tryStartAndroidMedia3({
    required PlayerEngineSettings engineSettings,
    required SubtitleStyleConfig subtitleStyle,
    required Duration startPosition,
    required bool autoPlay,
  }) async {
    if (_teardown.isDisposed || !mounted) return false;
    await _disposeAndroidMedia3Only();
    final m3 = AndroidMedia3Engine();
    final ok = await m3.initialize(
      audioPassthroughMode: engineSettings.effectiveAudioPassthroughMode,
    );
    if (!ok || _teardown.isDisposed || !mounted) {
      await m3.dispose();
      return false;
    }

    _androidMedia3 = m3;
    _attachMedia3Listeners(m3);
    _update(() => _activeKernel = FiraActivePlaybackKernel.androidMedia3);

    await m3.applySubtitleStyle(
      subtitleStyle,
      hdrBrightness: subtitleStyle.luminance,
    );
    await m3.setAspectRatio(engineSettings.aspectRatio);
    if (engineSettings.aspectRatio == FiraAspectRatioPreset.auto) {
      await m3.setBoxFit(_videoFit);
    }
    if ((_speed - 1.0).abs() > 0.01) await m3.setRate(_speed);
    if ((_volume - 100.0).abs() > 0.5) await m3.setVolume(_volume);
    if (_audioEnhance.hasFilters || _audioEnhance.clampedGain > 100.5) {
      await m3.setAudioEnhance(_audioEnhance);
    }
    if (_audioDelaySec.abs() > 0.001) {
      await m3.setAudioDelayMs((_audioDelaySec * 1000).round());
    }
    if (_subDelaySec.abs() > 0.001) {
      await m3.setSubtitleDelayMs((_subDelaySec * 1000).round());
    }

    final allowInsecureTls = await AndroidMedia3Engine.resolveAllowInsecureTls(
      core: _core,
      uri: _activeStreamUri,
      directSourceId: _directMediaRef?.sourceId,
    );
    if (_teardown.isDisposed || !mounted) {
      await _disposeAndroidMedia3Only();
      return false;
    }

    final appLocale = mounted
        ? Localizations.maybeLocaleOf(context)?.toLanguageTag()
        : null;
    final effectiveInitialAudio = _userChangedAudioTrack ? null : widget.initialAudioIndex;
    final effectiveInitialSub = _userChangedSubtitleTrack ? null : widget.initialSubtitleIndex;
    _media3InitialTrackApplier = Media3InitialTrackApplier(
      initialAudioIndex: effectiveInitialAudio, initialSubtitleIndex: effectiveInitialSub,
    );
    final autoMountCandidate = selectAutoMountSubtitleCandidate(
      downloadedSubtitles: _downloadedSubs,
      sidecarsAndTargetSubtitles: _sidecarSubs,
      engineSettings: engineSettings,
      initialSubtitleIndex: effectiveInitialSub,
      appLocale: appLocale,
    );
    final initialSelectedExternalSubUri =
        (autoMountCandidate != null && autoMountCandidate.uri)
            ? autoMountCandidate.id
            : null;

    final opened = await m3.open(
      uri: _activeStreamUri,
      httpHeaders: widget.httpHeaders,
      start: startPosition,
      autoPlay: autoPlay,
      externalSubtitles: _mergedExternalSubtitles,
      cacheEnabled: engineSettings.diskCacheEnabled,
      cacheMaxBytes: engineSettings.diskCacheMaxGb * 1024 * 1024 * 1024,
      allowInsecureTls: allowInsecureTls,
      audioPassthroughMode: engineSettings.effectiveAudioPassthroughMode,
      selectedExternalSubUri: initialSelectedExternalSubUri,
      initialAudioIndex: effectiveInitialAudio,
      initialSubtitleIndex: effectiveInitialSub,
    );
    if (!opened || _teardown.isDisposed || !mounted) {
      await _disposeAndroidMedia3Only();
      return false;
    }
    unawaited(
      AppDiagnosticLog.instance.info(
        'Player',
        'Android Media3 SurfaceView HDR/DV engine started at ${startPosition.inMilliseconds}ms',
      ),
    );
    return true;
  }

  void _attachMedia3Listeners(AndroidMedia3Engine m3) {
    _cancelMedia3Subs();
    _media3Subs.addAll([
      m3.positionStream.listen(_onPositionUpdate),
      m3.durationStream.listen((v) {
        if (_teardown.isDisposed) return;
        _durationVN.value = v;
        _syncPlatformMediaSession(force: true, duration: v);
        if (_chapters.isNotEmpty ||
            _persistedIntros.isNotEmpty ||
            _seriesSkipPref.hasCustomWindow) {
          final nextSegs = _computeSkipSegments(v);
          _update(() => _skipSegments = nextSegs);
        }
      }),
      m3.bufferStream.listen((v) {
        if (!_teardown.isDisposed) _bufferVN.value = v;
      }),
      m3.playingStream.listen((v) {
        if (_teardown.isDisposed) return;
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
        if (!_teardown.isDisposed && !_switchingKernel) _desiredPlaying = pwr;
      }),
      m3.bufferingStream.listen((v) {
        if (!_teardown.isDisposed) _onResilienceBufferingChanged(v, isMedia3: true);
      }),
      m3.completedStream.listen((done) {
        if (done &&
            mounted &&
            !_teardown.isDisposed &&
            !_playbackEndedVN.value &&
            !_sleepTimer.handleEpisodeCompleted()) {
          _handlePlaybackCompleted();
        }
      }),
      m3.widthStream.listen((v) {
        if (_teardown.isDisposed) return;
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
                _maybeApplyAutoFrameRate,
              ),
            );
          }
        }
      }),
      m3.heightStream.listen((v) {
        if (_teardown.isDisposed) return;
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
        if (_teardown.isDisposed) return;
        _update(() => _tracks = v);
        final pending = _media3InitialTrackApplier?.resolvePendingForTracks(v);
        if (pending?.audio != null) {
          _update(() => _activeTrack = _activeTrack.copyWith(audio: pending!.audio!));
          unawaited(_backendSelectAudioTrack(pending!.audio!));
        }
        if (pending?.subtitle != null) unawaited(_selectSubtitleTrack(pending!.subtitle!, persistPref: false));
      }),
      m3.activeTrackStream.listen((v) {
        if (!_teardown.isDisposed) _update(() => _activeTrack = v);
      }),
      m3.telemetryStream.listen((snap) {
        if (_teardown.isDisposed || !mounted) return;
        _telemetryVN.value = snap;
        if (_startupBadgesVN.value.isEmpty) {
          final badges = detectPlayerMediaFormatBadges(
            telemetry: snap,
            videoParams: _videoParams,
            activeTrack: _activeTrack,
            videoWidth: _videoWidth,
            videoHeight: _videoHeight,
            mediaTitle: widget.target.title,
          );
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
        if (_teardown.isDisposed || !mounted || chapters.isEmpty) return;
        if (_chapters.isEmpty) {
          _update(() {
            _chapters = chapters;
            _skipSegments = _computeSkipSegments();
          });
        }
      }),
      m3.errorStream.listen((msg) {
        if (_teardown.isDisposed || !mounted) return;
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

  void _cancelMedia3Subs() {
    for (final s in _media3Subs) {
      unawaited(s.cancel());
    }
    _media3Subs.clear();
  }

  Future<void> _disposeAndroidMedia3Only() async {
    _cancelMedia3Subs();
    final m3 = _androidMedia3;
    _androidMedia3 = null;
    if (m3 != null) {
      await m3.dispose();
    }
  }

  Future<void> _disposeNativeBackends() async {
    await _disposeAndroidMedia3Only();
    final pcHdr = _pcNativeHdr;
    _pcNativeHdr = null;
    if (pcHdr != null) {
      await pcHdr.detachFromPlayer(_player);
    }
  }

  /// Seamlessly switches playback kernel live at the exact current timestamp
  /// (e.g., Android `libmpv` ↔ `Media3 Hardware DV/HDR`, or PC `gpu-next HDR` ↔ `libmpv texture`).
  Future<void> _switchPlaybackKernelLive(
    FiraActivePlaybackKernel nextKernel, {
    String? reason,
    SubtitleTrack? pendingSubtitleTrack,
  }) async {
    if (_teardown.isDisposed ||
        !mounted ||
        nextKernel == _activeKernel ||
        _switchingKernel) {
      return;
    }
    _switchingKernel = true;
    _resetPlaybackRecoveryState();
    try {
      final previousKernel = _activeKernel;
      _androidKernelHandedOff = true;
      final resumePos = _positionVN.value;
      final shouldResumePlayback = resolveBackendSwitchAutoPlay(
        isPlaying: _playing,
        isBuffering: _bufferingVN.value,
        desiredPlaying: _isMedia3Active
            ? (_androidMedia3?.playWhenReady ?? _desiredPlaying)
            : _desiredPlaying,
      );
      _desiredPlaying = shouldResumePlayback;
      final baseSettings = ref.read(playerEngineSettingsProvider);
      final engineSettings =
          await PlayerEngineSettings.resolveWithDiskCacheSettings(
            _core,
            baseSettings,
          );
      final subtitleStyle = ref.read(subtitleStyleConfigProvider);
      final appLocale = mounted
          ? Localizations.maybeLocaleOf(context)?.toLanguageTag()
          : null;

      if (nextKernel == FiraActivePlaybackKernel.androidMedia3) {
        // Silence and pause libmpv before presenting Media3 SurfaceView.
        try {
          await _player.pause();
          await _player.stop();
        } catch (_) {}
        final ok = await _tryStartAndroidMedia3(
          engineSettings: engineSettings,
          subtitleStyle: subtitleStyle,
          startPosition: resumePos,
          autoPlay: shouldResumePlayback,
        );
        if (ok) {
          unawaited(_onV042MediaOpened(isMedia3: true));
          _showTransient(
            FiraTransientFeedback(
              icon: Icons.hd_rounded,
              label: reason ?? 'Media3 · True HDR / DV',
              accentColor: FiraPalette.darkFlameGold,
            ),
          );
          return;
        }
        // If Media3 init failed, continue on libmpv seamlessly.
        nextKernel = FiraActivePlaybackKernel.libmpvTexture;
      }

      if (nextKernel == FiraActivePlaybackKernel.pcNativeHdrMpv) {
        final ok = await _tryStartPcNativeHdrSurface(engineSettings);
        if (ok) {
          unawaited(_onV042MediaOpened(isMedia3: false));
          _showTransient(
            FiraTransientFeedback(
              icon: Icons.hd_rounded,
              label: reason ?? 'gpu-next · True 10-bit HDR',
              accentColor: FiraPalette.darkFlameGold,
            ),
          );
        }
        return;
      }

      // Target is libmpvTexture (either fallback from Media3 or user switched from PC Native HDR).
      await _disposeNativeBackends();
      await _restoreTextureVideoOutput(
        engineSettings,
        forceRestoreVo:
            previousKernel == FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      if (_teardown.isDisposed || !mounted) return;
      _update(() => _activeKernel = FiraActivePlaybackKernel.libmpvTexture);

      if (pendingSubtitleTrack != null) {
        // Prevent auto track-preference restoration from clobbering the user's
        // explicitly selected ASS/external subtitle after Media3 -> libmpv handoff.
        _trackPrefApplied = true;
        _pendingPostSwitchSubtitle =
            pendingSubtitleTrack.uri ? null : pendingSubtitleTrack;
      } else {
        _pendingPostSwitchSubtitle = null;
      }

      await openPlayerMediaTarget(
        player: _player,
        target: _buildActiveResumeTarget(resumePos),
        engineSettings: engineSettings,
        autoPlay: shouldResumePlayback,
        isMounted: () => mounted,
        isDisposed: () => _teardown.isDisposed,
        teardown: _teardown,
        httpHeaders: widget.httpHeaders,
        opticalDisc: widget.opticalDisc,
        bluraySettings: ref.read(blurayMenuSettingsProvider),
        subtitleStyle: subtitleStyle,
        startFromBeginning: false,
        appLocale: appLocale,
        deferExternalSubtitleMount:
            pendingSubtitleTrack != null || !_trackPrefApplied,
      );
      if (_teardown.isDisposed || !mounted) return;
      unawaited(_onV042MediaOpened(isMedia3: false));
      if (pendingSubtitleTrack != null && pendingSubtitleTrack.uri) {
        try {
          final decision = await _evaluateSubtitleRenderDecision(pendingSubtitleTrack);
          final mountedTrack = await mountSubtitleTrackOnPlayer(
            player: _player,
            track: pendingSubtitleTrack,
            subtitleStyle: subtitleStyle,
            renderDecision: decision,
          );
          if (mounted && !_teardown.isDisposed) {
            _update(
              () => _activeTrack = _activeTrack.copyWith(subtitle: mountedTrack),
            );
            if (!decision.pgsUnsupportedWarning) _saveTrackPreferences();
          }
        } catch (_) {}
      }
      if (reason != null && mounted && !_teardown.isDisposed) {
        _showTransient(
          FiraTransientFeedback(
            icon: Icons.subtitles_rounded,
            label: reason,
            accentColor: FiraPalette.darkCinemaCyan,
          ),
        );
      }
    } finally {
      _switchingKernel = false;
    }
  }

  Future<void> _retryPlaybackFromError() async {
    if (_teardown.isDisposed || !mounted) return;
    _resetPlaybackRecoveryState(resetDirectLinkBudget: true);
    final resumePos = _positionVN.value;
    if (_isMedia3Active) {
      final allowInsecureTls =
          await AndroidMedia3Engine.resolveAllowInsecureTls(
            core: _core,
            uri: _activeStreamUri,
            directSourceId: _directMediaRef?.sourceId,
          );
      if (_teardown.isDisposed || !mounted || !_isMedia3Active) return;
      await _androidMedia3!.open(
        uri: _activeStreamUri,
        httpHeaders: widget.httpHeaders,
        start: resumePos,
        autoPlay: true,
        externalSubtitles: _mergedExternalSubtitles,
        allowInsecureTls: allowInsecureTls,
        audioPassthroughMode:
            ref.read(playerEngineSettingsProvider).effectiveAudioPassthroughMode,
      );
      return;
    }
    final settings = await PlayerEngineSettings.resolveWithDiskCacheSettings(
      _core,
      ref.read(playerEngineSettingsProvider),
    );
    await openPlayerMediaTarget(
      player: _player,
      target: _buildActiveResumeTarget(resumePos),
      engineSettings: settings,
      autoPlay: true,
      isMounted: () => mounted,
      isDisposed: () => _teardown.isDisposed,
      teardown: _teardown,
      httpHeaders: widget.httpHeaders,
      opticalDisc: widget.opticalDisc,
      bluraySettings: ref.read(blurayMenuSettingsProvider),
      subtitleStyle: ref.read(subtitleStyleConfigProvider),
      startFromBeginning: false,
      deferExternalSubtitleMount: true,
    );
  }

  Future<void> _switchToSoftwareDecodeAndReopen() async {
    if (_teardown.isDisposed || !mounted) return;
    _resetPlaybackRecoveryState();
    final current = ref.read(playerEngineSettingsProvider);
    final swSettings = current.copyWith(hwdecMode: FiraHwdecMode.software);
    _hwdecWatcher.updateRequestedMode(FiraHwdecMode.software);
    _persistEngineSettings((s) => s.copyWith(hwdecMode: FiraHwdecMode.software));
    if (_isMedia3Active) {
      await _switchPlaybackKernelLive(
        FiraActivePlaybackKernel.libmpvTexture,
        reason: 'SW Decode · libmpv',
      );
      return;
    }
    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('hwdec', 'no');
      } catch (_) {}
    }
    final resolved = await PlayerEngineSettings.resolveWithDiskCacheSettings(
      _core,
      swSettings,
    );
    await openPlayerMediaTarget(
      player: _player,
      target: _buildActiveResumeTarget(_positionVN.value),
      engineSettings: resolved,
      autoPlay: true,
      isMounted: () => mounted,
      isDisposed: () => _teardown.isDisposed,
      teardown: _teardown,
      httpHeaders: widget.httpHeaders,
      opticalDisc: widget.opticalDisc,
      bluraySettings: ref.read(blurayMenuSettingsProvider),
      subtitleStyle: ref.read(subtitleStyleConfigProvider),
      startFromBeginning: false,
      deferExternalSubtitleMount: true,
    );
    if (mounted && !_teardown.isDisposed) {
      _showTransient(
        const FiraTransientFeedback(
          icon: Icons.memory_rounded,
          label: 'SW Decode (hwdec=no)',
          accentColor: FiraPalette.darkCinemaCyan,
        ),
      );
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
    unawaited(_loadChaptersDelayed());
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 500),
        _refreshStartupFormatBadges,
      ),
    );
  }
}
