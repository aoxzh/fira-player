// SPDX-License-Identifier: MPL-2.0
// Desktop native HDR (`d3d11` / `macos_edr_gl` / `wayland_cm_egl`), Windows
// Auto-HDR activation, live telemetry decoration, and post-open HDR/DV
// auto-escalation helpers split out of `video_player_page_*.dart`.

part of 'video_player_page.dart';

extension _VideoPlayerDesktopHdr on _VideoPlayerPageState {
  /// Attempts to attach the PC native HDR surface (`d3d11` `--wid` on Windows,
  /// `macos_edr_gl` / `wayland_cm_egl` `mpv_render_context` on macOS/Linux).
  /// Returns `true` when successfully bound to `_player`; `false` falls back
  /// cleanly to `media_kit`'s standard texture `VideoController`.
  Future<bool> _tryStartPcNativeHdrSurface(PlayerEngineSettings settings) async {
    if (!PcNativeHdrSurfaceController.isDesktopPlatform || _teardown.isDisposed) {
      return false;
    }
    final isRenderApiPlatform = !kIsWeb && !Platform.isWindows;
    int? mpvHandle;
    String? libmpvPath;
    if (isRenderApiPlatform) {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        try {
          await platform.setProperty('vo', 'libmpv');
          await platform.setProperty('vid', 'auto');
        } catch (_) {}
      }
      final params =
          await PcNativeHdrSurfaceController.resolvePlayerRenderApiParams(
            _player,
          );
      if (params == null || _teardown.isDisposed || !mounted) return false;
      mpvHandle = params.handle;
      libmpvPath = params.libmpvPath;
    }
    final ctrl = _pcNativeHdr ??
        PcNativeHdrSurfaceController(
          onHdrCapabilityChanged: _onDesktopHdrCapabilityChanged,
        );
    _pcNativeHdr = ctrl;
    final att = await ctrl.attach(
      hdrEnabled: settings.hdrToneMapping != FiraHdrToneMapping.reinhard,
      mpvHandle: mpvHandle,
      libmpvPath: libmpvPath,
    );
    if (att == null || _teardown.isDisposed || !mounted) {
      if (att != null || ctrl.enabledWindowsHdr) {
        await ctrl.detachFromPlayer(_player);
      }
      _pcNativeHdr = null;
      return false;
    }
    final bound = await ctrl.bindToPlayer(
      _player,
      settings: settings,
      hdrOutputEnabled: settings.hdrToneMapping != FiraHdrToneMapping.reinhard,
    );
    if (!bound || _teardown.isDisposed || !mounted) {
      await ctrl.detachFromPlayer(_player);
      _pcNativeHdr = null;
      return false;
    }
    _hdrSurfaces.lastDesktopHdrConfigSig = null;
    _update(() => _activeKernel = FiraActivePlaybackKernel.pcNativeHdrMpv);
    if (att.requiresOpaqueChromeSync) {
      _ensureWindowsChromeSync(ctrl);
      _syncWindowsHdrChrome(force: true);
    } else if (att.isRenderApi) {
      unawaited(_configureDesktopRenderApiHdrForCurrentVideo());
    }
    if (!kIsWeb &&
        Platform.isWindows &&
        settings.autoWindowsHdr &&
        att.hdrDisplayActive &&
        att.sdrWhiteNits > 0) {
      unawaited(
        PcNativeHdrSurfaceController.applySubtitleLuminanceToPlayer(
          player: _player,
          sdrWhiteNits: att.sdrWhiteNits,
          baseLuminance: ref.read(subtitleStyleConfigProvider).luminance,
          formatMpvSubColor: (l) => formatMpvColor(
            ref.read(subtitleStyleConfigProvider).colorPreset.color,
            luminance: l,
          ),
        ),
      );
    }
    unawaited(
      AppDiagnosticLog.instance.info(
        'Player',
        'PC Native HDR attached (${att.backend}, mode=${att.renderMode}, bitDepth=${att.bitDepth}, hdrActive=${att.hdrDisplayActive}, maxNits=${att.maxLuminanceNits.toStringAsFixed(0)}, sdrWhite=${att.sdrWhiteNits.toStringAsFixed(0)})',
      ),
    );
    return true;
  }

  Future<bool> _triggerWinAutoHdr(
    PlayerEngineSettings s, {
    required String trigger,
    bool probe = false,
  }) {
    final capturedUri = _activeStreamUri;
    final capturedPreset = _qualityPreset;
    // Decouple Auto-HDR liveness from kernel-switch generation bumps so
    // escalating `libmpvTexture -> pcNativeHdrMpv` never triggers a rollback
    // inside an in-flight `ensureEnabledForHdrPlayback`, while still rolling
    // back on dispose, episode/quality switch, or user disabling autoWindowsHdr.
    bool isStreamAlive() =>
        !_teardown.isDisposed &&
        mounted &&
        !_handingOffToReplacement &&
        !_switchingEpisode &&
        _activeStreamUri == capturedUri &&
        _qualityPreset == capturedPreset &&
        ref.read(playerEngineSettingsProvider).autoWindowsHdr;
    return (_pcNativeHdr ??= PcNativeHdrSurfaceController(
      onHdrCapabilityChanged: _onDesktopHdrCapabilityChanged,
    )).runWindowsAutoHdr(
      trigger: trigger,
      probe: probe,
      autoWindowsHdr: s.autoWindowsHdr,
      player: _player,
      isActive: isStreamAlive,
      updateColorspaceHint: () => _isPcNativeHdrActive,
      gammaHint: () => _videoParams.gamma,
      colorMatrixHint: () => _videoParams.colormatrix,
      baseSubtitleLuminance: () =>
          ref.read(subtitleStyleConfigProvider).luminance,
      formatMpvSubColor: (l) => formatMpvColor(
        ref.read(subtitleStyleConfigProvider).colorPreset.color,
        luminance: l,
      ),
      onLog: (lv, m) => unawaited(
        lv == 'warn'
            ? AppDiagnosticLog.instance.warn('Player', m)
            : AppDiagnosticLog.instance.info('Player', m),
      ),
      onChanged: () {
        if (_isPcNativeHdrActive && isStreamAlive()) {
          _telemetryVN.value = _decorateLibmpvTelemetry(_telemetryVN.value);
        }
        _showTransient(
          const FiraTransientFeedback(
            icon: Icons.hdr_on_rounded,
            label: 'Windows HDR · Auto',
            accentColor: FiraPalette.darkFlameGold,
          ),
        );
      },
      onRestoredToSdr: () {
        if (!isStreamAlive()) return;
        if (_isPcNativeHdrActive) {
          _telemetryVN.value = _decorateLibmpvTelemetry(_telemetryVN.value);
          final currentSettings = ref.read(playerEngineSettingsProvider);
          if (currentSettings.playbackBackendMode ==
                  FiraPlaybackBackendMode.auto &&
              !_switchingKernel) {
            _androidKernelHandedOff = false;
            unawaited(
              _switchPlaybackKernelLive(
                FiraActivePlaybackKernel.libmpvTexture,
                reason: 'libmpv SDR',
                markHandedOff: false,
              ),
            );
          }
        }
      },
    );
  }

  void _scheduleWinAutoHdrProbe(PlayerEngineSettings engineSettings) {
    if (kIsWeb || !Platform.isWindows || !engineSettings.autoWindowsHdr) {
      return;
    }
    final capturedUri = _activeStreamUri;
    final capturedPreset = _qualityPreset;
    unawaited(
      _triggerWinAutoHdr(
        engineSettings,
        trigger: 'probed',
        probe: true,
      ).then((hdrActive) {
        if (!hdrActive ||
            _teardown.isDisposed ||
            !mounted ||
            _handingOffToReplacement ||
            _switchingEpisode ||
            _activeStreamUri != capturedUri ||
            _qualityPreset != capturedPreset ||
            _isPcNativeHdrActive ||
            _switchingKernel ||
            _hdrSurfaces.pcNativeHdrFallbackAttempted) {
          return;
        }
        final latestSettings = ref.read(playerEngineSettingsProvider);
        if (latestSettings.playbackBackendMode ==
                FiraPlaybackBackendMode.auto &&
            latestSettings.autoWindowsHdr) {
          unawaited(
            _maybeApplyAndroidDolbyVisionProfile5Fix(
              forceRecheck: true,
              sessionGen: _sessionController.generation,
            ),
          );
        }
      }),
    );
  }

  /// Prepares Windows Auto-HDR and native underlay surfaces before replacing
  /// [VideoPlayerPage] with another episode/route/playlist so outgoing
  /// teardown never races with the incoming page on the singleton host
  /// `HdrSurfaceController`.
  Future<void> _prepareWindowsHdrBeforeTargetReplacement({
    FiraPlaybackTarget? nextTarget,
  }) async {
    if (_teardown.isDisposed) return;
    final ctrl = _pcNativeHdr;
    if (!kIsWeb &&
        Platform.isWindows &&
        ctrl != null &&
        ctrl.enabledWindowsHdr) {
      final nextLooksHdr =
          nextTarget != null &&
          ((nextTarget.dolbyVisionProfile != null &&
                  nextTarget.dolbyVisionProfile! > 0) ||
              FiraPlaybackBackendResolver.targetLooksHdrOrDolbyVision(
                title: nextTarget.title,
                uri: nextTarget.uri,
                container: nextTarget.container,
              ));
      if (!nextLooksHdr) {
        final subStyle = ref.read(subtitleStyleConfigProvider);
        await ctrl.restoreForSdrPlayback(
          player: _player,
          updateColorspaceHint: _isPcNativeHdrActive,
          baseSubtitleLuminance: subStyle.luminance,
          formatMpvSubColor: (l) =>
              formatMpvColor(subStyle.colorPreset.color, luminance: l),
          onLog: (lv, m) => unawaited(
            lv == 'warn'
                ? AppDiagnosticLog.instance.warn('Player', m)
                : AppDiagnosticLog.instance.info('Player', m),
          ),
          trigger: 'episode_switch',
        );
      }
    }
    if (_androidMedia3 != null ||
        _hdrSurfaces.androidMpvHdr != null ||
        _pcNativeHdr != null) {
      try {
        await _disposeNativeBackends().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  /// Synchronizes Windows Auto-HDR and desktop native HDR kernel after a
  /// same-session stream reopen (e.g., 4K HDR <-> 1080p SDR quality switch).
  Future<void> _syncWindowsHdrAfterSameSessionReopen(
    PlayerEngineSettings settings, {
    required String activeUri,
    required PlayerQualityPreset activePreset,
    required int sessionGen,
  }) async {
    if (kIsWeb || !Platform.isWindows) return;
    bool isStale() =>
        _teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(sessionGen);
    if (isStale()) return;

    final isTranscodedSdr = activePreset != PlayerQualityPreset.original;
    if (isTranscodedSdr) {
      final ctrl = _pcNativeHdr;
      if (ctrl != null && ctrl.enabledWindowsHdr) {
        final subStyle = ref.read(subtitleStyleConfigProvider);
        await ctrl.restoreForSdrPlayback(
          player: _player,
          updateColorspaceHint: _isPcNativeHdrActive,
          baseSubtitleLuminance: subStyle.luminance,
          formatMpvSubColor: (l) =>
              formatMpvColor(subStyle.colorPreset.color, luminance: l),
          onLog: (lv, m) => unawaited(
            lv == 'warn'
                ? AppDiagnosticLog.instance.warn('Player', m)
                : AppDiagnosticLog.instance.info('Player', m),
          ),
          trigger: 'quality_sdr',
        );
        if (isStale()) return;
        if (_isPcNativeHdrActive) {
          _telemetryVN.value = _decorateLibmpvTelemetry(_telemetryVN.value);
        }
      }
      if (settings.playbackBackendMode == FiraPlaybackBackendMode.auto &&
          _isPcNativeHdrActive &&
          !_switchingKernel) {
        _androidKernelHandedOff = false;
        await _switchPlaybackKernelLive(
          FiraActivePlaybackKernel.libmpvTexture,
          reason: 'libmpv SDR',
          markHandedOff: false,
        );
      }
      return;
    }

    _androidKernelHandedOff = false;
    _hdrSurfaces.pcNativeHdrFallbackAttempted = false;
    final looksHdr =
        (widget.target.dolbyVisionProfile != null &&
            widget.target.dolbyVisionProfile! > 0) ||
        FiraPlaybackBackendResolver.targetLooksHdrOrDolbyVision(
          title: widget.target.title,
          uri: activeUri,
          container: widget.target.container,
        );
    if (settings.autoWindowsHdr && looksHdr) {
      await _triggerWinAutoHdr(settings, trigger: 'hint');
      if (isStale()) return;
    }
    _scheduleWinAutoHdrProbe(settings);
    if (settings.playbackBackendMode == FiraPlaybackBackendMode.auto &&
        !_isPcNativeHdrActive &&
        !_switchingKernel) {
      unawaited(
        _maybeApplyAndroidDolbyVisionProfile5Fix(
          forceRecheck: true,
          sessionGen: sessionGen,
        ),
      );
    }
  }

  FiraLivePlaybackTelemetry _decorateLibmpvTelemetry(
    FiraLivePlaybackTelemetry snap,
  ) {
    final kernel = _activeKernel == FiraActivePlaybackKernel.libmpvTexture
        ? null
        : _activeKernel.shortTag;
    final att = _pcNativeHdr?.attachment;
    final pcHdrVerified =
        _isPcNativeHdrActive &&
        att != null &&
        ((_pcNativeHdr?.hdrOutputVerified ?? false) ||
            (!att.isRenderApi && att.hdrDisplayActive));
    final androidHdrVerified =
        _isAndroidMpvHdrActive &&
        (_hdrSurfaces.androidMpvHdr?.state.hdrColorModeActive ?? false) &&
        (snap.voCurrent?.toLowerCase() == 'gpu-next');
    final nativeHdrOut =
        snap.isNativeHdrOutput || pcHdrVerified || androidHdrVerified;
    if (kernel == snap.playbackKernel &&
        nativeHdrOut == snap.isNativeHdrOutput) {
      return snap;
    }
    return FiraLivePlaybackTelemetry(
      hwdecCurrent: snap.hwdecCurrent,
      voCurrent: snap.voCurrent,
      videoCodec: snap.videoCodec,
      videoCodecDesc: snap.videoCodecDesc,
      audioCodec: snap.audioCodec,
      audioCodecDesc: snap.audioCodecDesc,
      audioChannels: snap.audioChannels,
      videoWidth: snap.videoWidth,
      videoHeight: snap.videoHeight,
      actualFps: snap.actualFps,
      droppedFrames: snap.droppedFrames,
      videoBitrateBps: snap.videoBitrateBps,
      cacheSpeedBps: snap.cacheSpeedBps,
      cacheDurationSec: snap.cacheDurationSec,
      colorMatrix: snap.colorMatrix,
      videoPrimaries: snap.videoPrimaries,
      videoGamma: snap.videoGamma,
      videoOutGamma: snap.videoOutGamma,
      hdrPeak: snap.hdrPeak,
      dolbyVisionProfile: snap.dolbyVisionProfile,
      playbackKernel: kernel ?? snap.playbackKernel,
      isNativeHdrOutput: nativeHdrOut,
    );
  }

  Future<void> _configureDesktopRenderApiHdrForCurrentVideo({
    int? sessionGen,
  }) async {
    final gen = sessionGen ?? _sessionController.generation;
    final ctrl = _pcNativeHdr;
    final att = ctrl?.attachment;
    if (_teardown.isDisposed ||
        !mounted ||
        !_isPcNativeHdrActive ||
        !_sessionController.isCurrentGeneration(gen) ||
        ctrl == null ||
        att == null ||
        !att.isRenderApi) {
      return;
    }
    final gamma =
        (_telemetryVN.value.videoGamma ?? _videoParams.gamma ?? '').toLowerCase();
    final primaries =
        (_telemetryVN.value.videoPrimaries ?? _videoParams.primaries ?? '')
            .toLowerCase();
    final matrix =
        (_telemetryVN.value.colorMatrix ?? _videoParams.colormatrix ?? '')
            .toLowerCase();
    final dvProfile =
        _telemetryVN.value.dolbyVisionProfile ?? widget.target.dolbyVisionProfile;
    final isHlg = gamma.contains('hlg') || gamma.contains('arib-std-b67');
    final isHdr =
        dvProfile != null ||
        matrix.contains('dolbyvision') ||
        gamma.contains('pq') ||
        gamma.contains('smpte2084') ||
        isHlg ||
        (primaries.contains('2020') && (_telemetryVN.value.hdrPeak ?? 1.0) > 1.2) ||
        FiraPlaybackBackendResolver.targetLooksHdrOrDolbyVision(
          title: widget.target.title,
          uri: _activeStreamUri,
          container: widget.target.container,
        );
    final enableHdr = isHdr && att.hdrDisplayActive;
    final outPrimaries = primaries.contains('p3') ? 'display-p3' : 'bt.2020';
    final outTransfer = isHlg ? 'hlg' : 'pq';
    final sig =
        '$enableHdr:$outPrimaries:$outTransfer:${att.maxLuminanceNits.round()}';
    if (_hdrSurfaces.lastDesktopHdrConfigSig == sig) return;
    _hdrSurfaces.lastDesktopHdrConfigSig = sig;
    final ok = await ctrl.configureHdrOutput(
      enabled: enableHdr,
      primaries: outPrimaries,
      transfer: outTransfer,
      maxLuminanceNits: att.maxLuminanceNits > 0 ? att.maxLuminanceNits : null,
      player: _player,
      settings: ref.read(playerEngineSettingsProvider),
    );
    if (!mounted ||
        _teardown.isDisposed ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    if (ok && enableHdr) {
      _telemetryVN.value = _decorateLibmpvTelemetry(_telemetryVN.value);
    }
  }

  void _onDesktopHdrCapabilityChanged(DesktopHdrCapability cap) {
    if (_teardown.isDisposed || !mounted || !_isPcNativeHdrActive) return;
    _hdrSurfaces.lastDesktopHdrConfigSig = null;
    final att = _pcNativeHdr?.attachment;
    if (att != null && att.isRenderApi && !cap.supported) {
      if (!_hdrSurfaces.pcNativeHdrFallbackAttempted && !_switchingKernel) {
        _hdrSurfaces.pcNativeHdrFallbackAttempted = true;
        unawaited(
          _switchPlaybackKernelLive(
            FiraActivePlaybackKernel.libmpvTexture,
            reason: 'libmpv SDR',
          ),
        );
      }
      return;
    }
    unawaited(_configureDesktopRenderApiHdrForCurrentVideo());
  }

  /// Switches live from `libmpvTexture` to macOS EDR / Linux Wayland `render_api`
  /// native HDR by recreating `_player` without a `VideoController` so
  /// `mpv_render_context` never collides with Flutter's texture controller.
  Future<bool> _switchToPcNativeHdrRenderApiLive({
    required int sessionGen,
    required Duration resumePos,
    required bool shouldResumePlayback,
    required PlayerEngineSettings engineSettings,
    required SubtitleStyleConfig subtitleStyle,
    required FiraKernelHandoffPlan handoffPlan,
    required TrackHandoffSnapshot trackHandoff,
    required String? appLocale,
    String? reason,
  }) async {
    bool isStale() =>
        _teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(sessionGen);
    await _disposeNativeBackends();
    if (isStale()) return false;
    final recreated = await _recreateLibmpvPlayerForKernelSwitch(
      engineSettings,
      attachTextureController: false,
    );
    if (!recreated || isStale()) return false;
    final ok = await _tryStartPcNativeHdrSurface(engineSettings);
    if (isStale()) return false;
    if (!ok) {
      _hdrSurfaces.pcNativeHdrFallbackAttempted = true;
      await _recreateLibmpvPlayerForKernelSwitch(
        engineSettings,
        attachTextureController: true,
      );
      return false;
    }
    _libmpvBackend.kernel = FiraActivePlaybackKernel.pcNativeHdrMpv;
    _backendCoordinator.attachBackend(
      _libmpvBackend,
      sessionGeneration: sessionGen,
    );
    final effectivePendingSub = handoffPlan.preservedSubtitleTrack;
    if (handoffPlan.overridesAutoTrackPreferences) {
      _trackController.setPendingPostSwitchIdentities(
        audio: trackHandoff.audioIdentity,
        subtitle: (effectivePendingSub != null && effectivePendingSub.uri)
            ? null
            : trackHandoff.subtitleIdentity,
        suppressAutoPreferenceRestore: true,
      );
    }
    await openPlayerMediaTarget(
      player: _player,
      target: _buildActiveResumeTarget(resumePos),
      engineSettings: engineSettings,
      autoPlay: shouldResumePlayback,
      isMounted: () => mounted && _sessionController.isCurrentGeneration(sessionGen),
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
      preservePcNativeHdrSurfaceProps: true,
      preserveAdrenoHdrComputePeak: _isPcNativeHdrAdreno,
    );
    if (isStale()) return true;
    unawaited(
      _reapplyLibmpvPlaybackStateAfterOpen(
        engineSettings,
        restoreDelaysAndVolume: true,
        sessionGen: sessionGen,
      ),
    );
    unawaited(_configureDesktopRenderApiHdrForCurrentVideo(sessionGen: sessionGen));
    unawaited(_onV042MediaOpened(isMedia3: false, sessionGen: sessionGen));
    if (effectivePendingSub != null && effectivePendingSub.uri) {
      try {
        final decision = await _evaluateSubtitleRenderDecision(
          effectivePendingSub,
        );
        if (isStale()) return true;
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
        }
      } catch (_) {}
    }
    if (!isStale()) {
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.hd_rounded,
          label: reason ?? 'Native HDR10 · EDR',
          accentColor: FiraPalette.darkFlameGold,
        ),
      );
    }
    return true;
  }

  Future<void> _handleBackendModeChangedInPlayer(
    PlayerEngineSettings settings,
  ) async {
    final gen = _sessionController.generation;
    if (_teardown.isDisposed || !mounted) return;
    final doviCap = await _ensureDoviBuildCapability();
    if (_teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    final decision =
        await FiraPlaybackBackendResolver.resolveInitialKernelDecisionAsync(
          mode: settings.playbackBackendMode,
          isAndroid: !kIsWeb && Platform.isAndroid,
          isDesktop: PcNativeHdrSurfaceController.isDesktopPlatform,
          title: widget.target.title,
          uri: _activeStreamUri,
          container: widget.target.container,
          opticalDisc: widget.opticalDisc,
          externalSubtitles: _mergedExternalSubtitles,
          dolbyVisionProfile:
              _telemetryVN.value.dolbyVisionProfile ??
              widget.target.dolbyVisionProfile,
          dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
          autoWindowsHdr: settings.autoWindowsHdr,
          windowsNativeHdrAvailable:
              (!kIsWeb &&
                  Platform.isWindows &&
                  _isPcNativeHdrActive &&
                  (_pcNativeHdr?.attachment?.hdrDisplayActive ?? false))
              ? true
              : null,
          hasHdrOrDvHint: _hasLiveOrTargetHdrHint,
          doviBuildCapability: doviCap,
        );
    if (_teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    _recordDoviRoutingDecision(decision, sessionGen: gen);
    if (decision.kernel != _activeKernel) {
      await _switchPlaybackKernelLive(
        decision.kernel,
        reason: decision.kernel.shortTag,
        routingDecision: decision,
      );
    }
  }

  Future<void> _maybeApplyAndroidDolbyVisionProfile5Fix({
    bool forceRecheck = false,
    int? sessionGen,
  }) async {
    final gen = sessionGen ?? _sessionController.generation;
    bool isStale() =>
        _teardown.isDisposed ||
        !mounted ||
        _isMedia3Active ||
        _switchingKernel ||
        !_sessionController.isCurrentGeneration(gen);
    if (isStale() || _checkingDv5Fix) {
      return;
    }
    _checkingDv5Fix = true;
    try {
      final settings = ref.read(playerEngineSettingsProvider);
      if (!kIsWeb &&
          Platform.isAndroid &&
          !_androidKernelHandedOff &&
          settings.playbackBackendMode == FiraPlaybackBackendMode.auto) {
        final snap = await MpvEngineConfigurator.queryTelemetry(_player);
        if (isStale()) return;
        final activeSub = _activeTrack.subtitle;
        final activeSubStr =
            '${activeSub.codec ?? ''} ${activeSub.title ?? ''}'.toLowerCase();
        final activeSubIsAss =
            activeSub.id != 'no' &&
            (activeSubStr.contains('ass') || activeSubStr.contains('ssa'));
        final isOptical = FiraPlaybackBackendResolver.isOpticalDiscTarget(
          uri: _activeStreamUri,
          container: widget.target.container,
          opticalDisc: widget.opticalDisc,
        );
        final hasExternalAss = FiraPlaybackBackendResolver.hasStyledAssSubtitle(
          _mergedExternalSubtitles,
        );
        final media3Blocked = isOptical || activeSubIsAss || hasExternalAss;
        if (!_isAndroidMpvHdrActive &&
            !hasExternalAss &&
            await FiraPlaybackBackendResolver
                .shouldAutoEscalateAndroidToMedia3Async(
          mode: settings.playbackBackendMode,
          isAndroid: true,
          isOpticalDisc: isOptical,
          alreadyHandedOff: _androidKernelHandedOff,
          dolbyVisionProfile: snap.dolbyVisionProfile,
          targetDolbyVisionProfile: widget.target.dolbyVisionProfile,
          dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
          videoGamma: snap.videoGamma,
          colorMatrix: snap.colorMatrix,
          activeSubtitleIsAss: activeSubIsAss,
        )) {
          if (isStale()) return;
          final effectiveDvProfile =
              snap.dolbyVisionProfile ?? widget.target.dolbyVisionProfile;
          final media3Decision = FiraPlaybackRoutingDecision(
            kernel: FiraActivePlaybackKernel.androidMedia3,
            reason: effectiveDvProfile != null
                ? 'Android Media3 hardware Dolby Vision P$effectiveDvProfile auto-escalation'
                : 'Android Media3 native HDR10/HLG auto-escalation',
            doviP5Confidence: effectiveDvProfile == 5
                ? DoviP5OutputConfidence.platformNativeDovi
                : DoviP5OutputConfidence.notApplicable,
            mitigationTier: effectiveDvProfile != null
                ? DoviP5MitigationTier.platformNativeDovi
                : DoviP5MitigationTier.unmitigatedFallback,
            doviBuildCapability: _effectiveDoviBuildCapability,
          );
          await _switchPlaybackKernelLive(
            FiraActivePlaybackKernel.androidMedia3,
            reason: effectiveDvProfile != null
                ? 'Media3 · Hardware Dolby Vision'
                : 'Media3 · True 10-bit HDR',
            routingDecision: media3Decision,
          );
          return;
        }
        if (!_isAndroidMpvHdrActive &&
            !_hdrSurfaces.androidMpvHdrFallbackAttempted) {
          final doviCap = await _ensureDoviBuildCapability();
          if (isStale()) return;
          final escalationDecision = await FiraPlaybackBackendResolver
              .evaluateAndroidMpvHdr10EscalationAsync(
                mode: settings.playbackBackendMode,
                isAndroid: true,
                alreadyHandedOff: _androidKernelHandedOff,
                dolbyVisionProfile: snap.dolbyVisionProfile,
                targetDolbyVisionProfile: widget.target.dolbyVisionProfile,
                media3BlockedByOpticalOrAss: media3Blocked,
                doviBuildCapability: doviCap,
              );
          if (isStale()) return;
          if (escalationDecision.shouldEscalateToMpvHdr10) {
            await _switchPlaybackKernelLive(
              FiraActivePlaybackKernel.androidMpvHdr10,
              reason: 'libmpv · HDR10',
              routingDecision: escalationDecision,
            );
            return;
          }
          if (escalationDecision.blockedByMissingLibdoviCapability ||
              escalationDecision.isExperimentalCompatibilityAttempt) {
            _recordDoviRoutingDecision(escalationDecision, sessionGen: gen);
            unawaited(
              AppDiagnosticLog.instance.info(
                'Player',
                'Android DoVi P5 escalation gated: ${escalationDecision.reason}',
              ),
            );
          }
        }
      }

      if (!kIsWeb && Platform.isWindows && forceRecheck) {
        if (!settings.autoWindowsHdr &&
            (_pcNativeHdr?.enabledWindowsHdr ?? false)) {
          final subStyle = ref.read(subtitleStyleConfigProvider);
          final restored = await _pcNativeHdr!.restoreForSdrPlayback(
            player: _player,
            updateColorspaceHint: _isPcNativeHdrActive,
            baseSubtitleLuminance: subStyle.luminance,
            formatMpvSubColor: (l) =>
                formatMpvColor(subStyle.colorPreset.color, luminance: l),
            onLog: (lv, m) => unawaited(
              lv == 'warn'
                  ? AppDiagnosticLog.instance.warn('Player', m)
                  : AppDiagnosticLog.instance.info('Player', m),
            ),
            trigger: 'settings_disabled',
          );
          if (isStale()) return;
          if (restored && _isPcNativeHdrActive) {
            _telemetryVN.value = _decorateLibmpvTelemetry(_telemetryVN.value);
            if (settings.playbackBackendMode == FiraPlaybackBackendMode.auto) {
              _androidKernelHandedOff = false;
              await _switchPlaybackKernelLive(
                FiraActivePlaybackKernel.libmpvTexture,
                reason: 'libmpv SDR',
                markHandedOff: false,
              );
              return;
            }
          }
        } else if (settings.autoWindowsHdr &&
            _isPcNativeHdrActive &&
            !(_pcNativeHdr?.attachment?.hdrDisplayActive ?? false)) {
          // User toggled autoWindowsHdr ON in Settings while already attached
          // on pcNativeHdrMpv (e.g. explicit nativeHdr mode with OS HDR OFF).
          final isHdr =
              _hasLiveOrTargetHdrHint ||
              (await PcNativeHdrSurfaceController.probeVideoHdrSignal(
                    _player,
                    gammaHint: _videoParams.gamma,
                    colorMatrixHint: _videoParams.colormatrix,
                  ) ??
                  false);
          if (isStale()) return;
          if (isHdr) {
            await _triggerWinAutoHdr(settings, trigger: 'settings_enabled');
            if (isStale()) return;
          }
        } else if (settings.autoWindowsHdr &&
            !_isPcNativeHdrActive &&
            !_hdrSurfaces.pcNativeHdrFallbackAttempted &&
            settings.playbackBackendMode == FiraPlaybackBackendMode.auto) {
          // Allow re-escalation if the user re-enabled autoWindowsHdr after
          // an earlier kernel handoff (only pcNativeHdrFallbackAttempted blocks
          // after an actual Windows native HDR attach/bind failure).
          _androidKernelHandedOff = false;
        }
      }

      if (!kIsWeb &&
          PcNativeHdrSurfaceController.isDesktopPlatform &&
          !_isPcNativeHdrActive &&
          !_androidKernelHandedOff &&
          !_hdrSurfaces.pcNativeHdrFallbackAttempted &&
          settings.playbackBackendMode == FiraPlaybackBackendMode.auto) {
        final isWindows = Platform.isWindows;
        var snap = await MpvEngineConfigurator.queryTelemetry(_player);
        if (isStale()) return;
        if (snap.videoGamma == null &&
            _videoParams.gamma == null &&
            snap.colorMatrix == null &&
            _videoParams.colormatrix == null &&
            snap.dolbyVisionProfile == null &&
            widget.target.dolbyVisionProfile == null) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          if (isStale()) return;
          snap = await MpvEngineConfigurator.queryTelemetry(_player);
          if (isStale()) return;
        }
        if (await FiraPlaybackBackendResolver
            .shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: settings.playbackBackendMode,
          isDesktop: true,
          isWindows: isWindows,
          alreadyHandedOff: _androidKernelHandedOff,
          dolbyVisionProfile: snap.dolbyVisionProfile,
          targetDolbyVisionProfile: widget.target.dolbyVisionProfile,
          videoGamma: snap.videoGamma ?? _videoParams.gamma,
          colorMatrix: snap.colorMatrix ?? _videoParams.colormatrix,
          autoWindowsHdr: settings.autoWindowsHdr,
        )) {
          if (isStale()) return;
          if (isWindows && settings.autoWindowsHdr) {
            final hdrActive = await _triggerWinAutoHdr(
              settings,
              trigger: 'probed',
            );
            if (isStale()) return;
            if (!hdrActive) {
              final cap =
                  await (_pcNativeHdr ?? PcNativeHdrSurfaceController())
                      .queryHdrCapability();
              if (isStale() || !cap.active) return;
            }
          }
          final desktopDecision =
              FiraPlaybackBackendResolver.resolveInitialKernelDecision(
                mode: settings.playbackBackendMode,
                isAndroid: false,
                isDesktop: true,
                isWindows: isWindows,
                title: widget.target.title,
                uri: _activeStreamUri,
                container: widget.target.container,
                hasHdrOrDvHint: true,
                dolbyVisionProfile:
                    snap.dolbyVisionProfile ?? widget.target.dolbyVisionProfile,
                dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
                windowsNativeHdrAvailable: isWindows,
                autoWindowsHdr: settings.autoWindowsHdr,
                desktopNativeHdrAvailable: !isWindows,
                doviBuildCapability: _effectiveDoviBuildCapability,
              );
          await _switchPlaybackKernelLive(
            FiraActivePlaybackKernel.pcNativeHdrMpv,
            reason: isWindows
                ? 'gpu-next · True 10-bit HDR'
                : 'Native HDR10 · EDR',
            routingDecision: desktopDecision,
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
              buildCapabilityOverride: _effectiveDoviBuildCapability,
              isCancelled: isStale,
            );
        if (isStale()) return;
        _hdrSurfaces.doviBuildCapability =
            outcome.buildCapability ?? _hdrSurfaces.doviBuildCapability;
        outcomeHandled = true;
        _handleDoviP5FixOutcome(outcome, settings: settings);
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
}
