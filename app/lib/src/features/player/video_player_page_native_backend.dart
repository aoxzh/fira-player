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
    if (_isMedia3Active) {
      await _androidMedia3!.play();
    } else {
      await _player.play();
    }
  }

  Future<void> _backendPause() async {
    if (_isMedia3Active) {
      await _androidMedia3!.pause();
    } else {
      await _player.pause();
    }
  }

  Future<void> _backendPlayOrPause() async {
    if (_isMedia3Active) {
      await _androidMedia3!.playOrPause();
    } else {
      await _player.playOrPause();
    }
  }

  Future<void> _backendSeek(Duration pos) async {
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

  Future<void> _backendSelectSubtitleTrack(SubtitleTrack track) async {
    if (_isMedia3Active) {
      final codec = '${track.codec ?? ''} ${track.title ?? ''}'.toLowerCase();
      final isAss = codec.contains('ass') || codec.contains('ssa');
      final mode = ref.read(playerEngineSettingsProvider).playbackBackendMode;
      if (isAss && mode == FiraPlaybackBackendMode.auto) {
        await _switchPlaybackKernelLive(
          FiraActivePlaybackKernel.libmpvTexture,
          reason: 'ASS/SSA → libmpv',
        );
        return;
      }
      await _androidMedia3!.selectSubtitleTrack(track);
    } else {
      await _player.setSubtitleTrack(track);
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
    final desired = FiraPlaybackBackendResolver.resolveInitialKernel(
      mode: engineSettings.playbackBackendMode,
      isAndroid: !kIsWeb && Platform.isAndroid,
      isDesktop: PcNativeHdrSurfaceController.isDesktopPlatform,
      title: widget.target.title,
      uri: widget.target.uri,
      container: widget.target.container,
      opticalDisc: widget.opticalDisc,
      externalSubtitles: _mergedExternalSubtitles,
    );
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
    return _controller ??= VideoController(
      _player,
      configuration: MpvEngineConfigurator.createVideoControllerConfiguration(
        settings,
      ),
    );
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
    final ok = await m3.initialize();
    if (!ok || _teardown.isDisposed || !mounted) {
      await m3.dispose();
      return false;
    }

    _androidMedia3 = m3;
    _attachMedia3Listeners(m3);
    _update(() => _activeKernel = FiraActivePlaybackKernel.androidMedia3);

    await m3.applySubtitleStyle(subtitleStyle);
    await m3.setBoxFit(_videoFit);
    if ((_speed - 1.0).abs() > 0.01) await m3.setRate(_speed);
    if ((_volume - 100.0).abs() > 0.5) await m3.setVolume(_volume);

    final opened = await m3.open(
      uri: widget.target.uri,
      httpHeaders: widget.httpHeaders,
      start: startPosition,
      autoPlay: autoPlay,
      externalSubtitles: _mergedExternalSubtitles,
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
        _playing = v;
        _playingVN.value = v;
        FiraWakelock.setKeepScreenOn(v);
        _syncAndroidAutoPip();
        _syncPlatformMediaSession(force: true);
        _maybeReportDirectLiveProgress(force: true);
      }),
      m3.bufferingStream.listen((v) {
        if (!_teardown.isDisposed) _bufferingVN.value = v;
      }),
      m3.completedStream.listen((done) {
        if (done &&
            mounted &&
            !_teardown.isDisposed &&
            !_sleepTimer.handleEpisodeCompleted()) {
          _handlePlaybackCompleted();
        }
      }),
      m3.widthStream.listen((v) {
        if (_teardown.isDisposed) return;
        _update(() => _videoWidth = v);
        if (v != null && v > 0) {
          _syncAndroidAutoPip();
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
        if (v != null && v > 0) _syncAndroidAutoPip();
      }),
      m3.tracksStream.listen((v) {
        if (!_teardown.isDisposed) _update(() => _tracks = v);
      }),
      m3.activeTrackStream.listen((v) {
        if (!_teardown.isDisposed) _update(() => _activeTrack = v);
      }),
      m3.telemetryStream.listen((snap) {
        if (_teardown.isDisposed || !mounted) return;
        _telemetryVN.value = snap;
        final badges = detectPlayerMediaFormatBadges(
          telemetry: snap,
          videoParams: _videoParams,
          activeTrack: _activeTrack,
          videoWidth: _videoWidth,
          videoHeight: _videoHeight,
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
  }) async {
    if (_teardown.isDisposed || !mounted || nextKernel == _activeKernel) return;
    _androidKernelHandedOff = true;
    final resumePos = _positionVN.value;
    final wasPlaying = _playing;
    final engineSettings = ref.read(playerEngineSettingsProvider);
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
        autoPlay: wasPlaying || widget.autoPlay,
      );
      if (ok) {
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
    _ensureTextureVideoController(engineSettings);
    _update(() => _activeKernel = FiraActivePlaybackKernel.libmpvTexture);
    final resumeTarget = FiraPlaybackTarget(
      itemId: widget.target.itemId,
      itemUid: widget.target.itemUid,
      title: widget.target.title,
      subtitle: widget.target.subtitle,
      uri: widget.target.uri,
      viaProxy: widget.target.viaProxy,
      container: widget.target.container,
      sizeBytes: widget.target.sizeBytes,
      resumePositionMs: resumePos.inMilliseconds,
      durationMs: widget.target.durationMs,
      externalSubtitles: widget.target.externalSubtitles,
    );
    await openPlayerMediaTarget(
      player: _player,
      target: resumeTarget,
      engineSettings: engineSettings,
      autoPlay: wasPlaying || widget.autoPlay,
      isMounted: () => mounted,
      isDisposed: () => _teardown.isDisposed,
      teardown: _teardown,
      httpHeaders: widget.httpHeaders,
      opticalDisc: widget.opticalDisc,
      bluraySettings: ref.read(blurayMenuSettingsProvider),
      subtitleStyle: subtitleStyle,
      startFromBeginning: false,
      appLocale: appLocale,
      deferExternalSubtitleMount: true,
    );
    if (reason != null && mounted && !_teardown.isDisposed) {
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.subtitles_rounded,
          label: reason,
          accentColor: FiraPalette.darkCinemaCyan,
        ),
      );
    }
  }
}
