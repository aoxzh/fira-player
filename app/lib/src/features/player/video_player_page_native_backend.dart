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
    if (_teardown.isDisposed) return;
    _desiredPlaying = true;
    await (_isMedia3Active ? _androidMedia3!.play() : _player.play());
  }

  Future<void> _backendPause() async {
    if (_teardown.isDisposed) return;
    _desiredPlaying = false;
    await (_isMedia3Active ? _androidMedia3!.pause() : _player.pause());
  }

  Future<void> _backendPlayOrPause() async {
    if (_teardown.isDisposed) return;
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
    if (_teardown.isDisposed) return;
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
    if (_teardown.isDisposed) return;
    if (_isMedia3Active) {
      await _androidMedia3!.setRate(rate);
    } else {
      await _player.setRate(rate);
    }
  }

  Future<void> _backendSetVolume(double vol) async {
    if (_teardown.isDisposed) return;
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
    if (_teardown.isDisposed) return;
    if (_isMedia3Active) {
      unawaited(_androidMedia3!.setBoxFit(fit));
    }
  }

  Future<void> _backendSetZoom(double scale) async {
    if (_teardown.isDisposed) return;
    if (_isMedia3Active) {
      await _androidMedia3!.setVideoZoom(scale);
    } else {
      await MpvEngineConfigurator.setVideoZoom(_player, scale);
    }
  }

  Future<void> _backendSelectAudioTrack(AudioTrack track) async {
    if (_teardown.isDisposed) return;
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
    final isWinAutoHdr = !kIsWeb && Platform.isWindows && engineSettings.autoWindowsHdr;
    if (isWinAutoHdr &&
        FiraPlaybackBackendResolver.targetLooksHdrOrDolbyVision(
          title: widget.target.title, uri: widget.target.uri, container: widget.target.container,
        )) {
      await _triggerWinAutoHdr(engineSettings, trigger: 'hint');
      if (_teardown.isDisposed || !mounted) return false;
    }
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
    if (isWinAutoHdr && !(_pcNativeHdr?.enabledWindowsHdr ?? false)) {
      unawaited(_triggerWinAutoHdr(engineSettings, trigger: 'probed', probe: true));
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
    if (!kIsWeb && Platform.isWindows && settings.autoWindowsHdr && att.hdrDisplayActive && att.sdrWhiteNits > 0) {
      unawaited(PcNativeHdrSurfaceController.applySubtitleLuminanceToPlayer(
        player: _player, sdrWhiteNits: att.sdrWhiteNits,
        baseLuminance: ref.read(subtitleStyleConfigProvider).luminance,
        formatMpvSubColor: (l) => formatMpvColor(ref.read(subtitleStyleConfigProvider).colorPreset.color, luminance: l),
      ));
    }
    unawaited(
      AppDiagnosticLog.instance.info(
        'Player',
        'PC Native HDR vo=gpu-next attached (${att.backend}, hdrActive=${att.hdrDisplayActive}, maxNits=${att.maxLuminanceNits.toStringAsFixed(0)}, sdrWhite=${att.sdrWhiteNits.toStringAsFixed(0)})',
      ),
    );
    return true;
  }

  Future<bool> _triggerWinAutoHdr(PlayerEngineSettings s, {required String trigger, bool probe = false}) =>
      (_pcNativeHdr ??= PcNativeHdrSurfaceController()).runWindowsAutoHdr(
        trigger: trigger, probe: probe, autoWindowsHdr: s.autoWindowsHdr, player: _player,
        isActive: () => !_teardown.isDisposed && mounted,
        updateColorspaceHint: () => _isPcNativeHdrActive,
        gammaHint: () => _videoParams.gamma, colorMatrixHint: () => _videoParams.colormatrix,
        baseSubtitleLuminance: () => ref.read(subtitleStyleConfigProvider).luminance,
        formatMpvSubColor: (l) => formatMpvColor(ref.read(subtitleStyleConfigProvider).colorPreset.color, luminance: l),
        onLog: (lv, m) => unawaited(lv == 'warn' ? AppDiagnosticLog.instance.warn('Player', m) : AppDiagnosticLog.instance.info('Player', m)),
        onChanged: () => _showTransient(const FiraTransientFeedback(icon: Icons.hdr_on_rounded, label: 'Windows HDR · Auto', accentColor: FiraPalette.darkFlameGold)),
      );

  /// Starts playback on Android's native Media3 / ExoPlayer (`SurfaceView` hardware
  /// `video/dolby-vision` + 10-bit HDR10/HLG). Returns `false` if unavailable so caller
  /// falls back seamlessly to `libmpv`.
  Future<bool> _tryStartAndroidMedia3({
    required PlayerEngineSettings engineSettings,
    required SubtitleStyleConfig subtitleStyle,
    required Duration startPosition,
    required bool autoPlay,
    FiraKernelHandoffPlan? handoffPlan,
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
    if ((_videoZoom - 1.0).abs() > 0.01) await m3.setVideoZoom(_videoZoom);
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
    final effectiveInitialAudio = handoffPlan != null
        ? handoffPlan.media3InitialAudioIndex
        : (_userChangedAudioTrack ? null : widget.initialAudioIndex);
    final effectiveInitialSub = handoffPlan != null
        ? handoffPlan.media3InitialSubtitleIndex
        : (_userChangedSubtitleTrack ? null : widget.initialSubtitleIndex);
    _media3InitialTrackApplier = Media3InitialTrackApplier(
      initialAudioIndex: effectiveInitialAudio, initialSubtitleIndex: effectiveInitialSub,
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
    bool isStale() =>
        _teardown.isDisposed || !identical(_androidMedia3, m3) || !_isMedia3Active;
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
                _maybeApplyAutoFrameRate,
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
        final pending = _media3InitialTrackApplier?.resolvePendingForTracks(v);
        if (pending?.audio != null) {
          _update(() => _activeTrack = _activeTrack.copyWith(audio: pending!.audio!));
          unawaited(_backendSelectAudioTrack(pending!.audio!));
        }
        if (pending?.subtitle != null) unawaited(_selectSubtitleTrack(pending!.subtitle!, persistPref: false));
      }),
      m3.activeTrackStream.listen((v) {
        if (!isStale()) _update(() => _activeTrack = v);
      }),
      m3.telemetryStream.listen((snap) {
        if (isStale() || !mounted) return;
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
        if (isStale() || !mounted || chapters.isEmpty) return;
        if (_chapters.isEmpty) {
          _update(() {
            _chapters = chapters;
            _skipSegments = _computeSkipSegments();
          });
        }
      }),
      m3.errorStream.listen((msg) {
        if (isStale() || !mounted || _switchingKernel || _switchingEpisode || _handingOffToReplacement) return;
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
          handoffPlan: handoffPlan,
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
        if (!kIsWeb && Platform.isWindows && engineSettings.autoWindowsHdr &&
            (FiraPlaybackBackendResolver.targetLooksHdrOrDolbyVision(title: widget.target.title, uri: widget.target.uri, container: widget.target.container) ||
                (await PcNativeHdrSurfaceController.probeVideoHdrSignal(_player, gammaHint: _videoParams.gamma, colorMatrixHint: _videoParams.colormatrix) ?? false))) {
          await _triggerWinAutoHdr(engineSettings, trigger: 'switch');
          if (_teardown.isDisposed || !mounted) return;
        }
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

      final effectivePendingSub = handoffPlan.preservedSubtitleTrack;
      if (handoffPlan.overridesAutoTrackPreferences) {
        // Prevent auto track-preference restoration from clobbering the user's
        // explicitly selected track or explicit "Subtitles Off" after kernel handoff.
        _trackPrefApplied = true;
        _pendingPostSwitchSubtitle =
            (effectivePendingSub != null && effectivePendingSub.uri)
                ? null
                : effectivePendingSub;
        _pendingPostSwitchAudio = handoffPlan.preservedAudioTrack;
      } else {
        _pendingPostSwitchSubtitle = null;
        _pendingPostSwitchAudio = null;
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
            handoffPlan.overridesAutoTrackPreferences || !_trackPrefApplied,
      );
      if (_teardown.isDisposed || !mounted) return;
      unawaited(
        _reapplyLibmpvPlaybackStateAfterOpen(
          engineSettings,
          restoreDelaysAndVolume: true,
        ),
      );
      unawaited(_onV042MediaOpened(isMedia3: false));
      if (effectivePendingSub != null && effectivePendingSub.uri) {
        try {
          final decision = await _evaluateSubtitleRenderDecision(effectivePendingSub);
          final mountedTrack = await mountSubtitleTrackOnPlayer(
            player: _player,
            track: effectivePendingSub,
            subtitleStyle: subtitleStyle,
            renderDecision: decision,
          );
          if (mounted && !_teardown.isDisposed) {
            _update(
              () => _activeTrack = _activeTrack.copyWith(subtitle: mountedTrack),
            );
            if (pendingSubtitleTrack != null && !decision.pgsUnsupportedWarning) {
              _saveTrackPreferences();
            }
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
