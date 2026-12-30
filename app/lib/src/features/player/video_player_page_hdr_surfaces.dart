// SPDX-License-Identifier: MPL-2.0
// Android Tier 2 `libmpv` HDR10 `SurfaceView` underlay wiring, live `Player`
// recreation between `libmpvTexture` <-> `androidMpvHdr10`, and Windows
// non-occluding HDR10 child `HWND` chrome synchronization for VideoPlayerPage.

part of 'video_player_page.dart';

/// Mutable `PlayerEngineControl` delegate so recreating `_player` during a live
/// `libmpvTexture <-> androidMpvHdr10` switch keeps `PlayerTeardownCoordinator`
/// pointed at the active `Player`.
class _SwitchablePlayerControl implements PlayerEngineControl {
  _SwitchablePlayerControl(this._player);

  Player _player;

  void replacePlayer(Player next) => _player = next;

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

class _HdrSurfaceSessionState {
  AndroidMpvHdrSurfaceController? androidMpvHdr;
  WindowsHdrChromeSync? windowsChromeSync;
  _SwitchablePlayerControl? switchableControl;
  MpvDoviBuildCapability? doviBuildCapability;
  final ValueNotifier<int> playerGenerationVN = ValueNotifier<int>(0);
  final GlobalKey topOsdKey = GlobalKey();
  final GlobalKey bottomOsdKey = GlobalKey();
  bool androidMpvHdrFallbackAttempted = false;
  bool pcNativeHdrFallbackAttempted = false;
  String? pendingAndroidMpvHdrFallbackReason;
  bool pendingAndroidMpvHdrVerify = false;
  int trackedOpenModalCount = 0;
  bool trackedCinemaDrawerDocked = false;
  double trackedCinemaDrawerWidth = 0.0;
  bool trackedPopupMenuOpen = false;
  bool postFrameChromeSyncScheduled = false;
  String? lastDesktopHdrConfigSig;
  Future<void>? nativeBackendsDisposeInFlight;
  VoidCallback? osdChromeListener;
  VoidCallback? endChromeListener;
  VoidCallback? errorChromeListener;
  VoidCallback? pipChromeListener;
}

extension _VideoPlayerHdrSurfaces on _VideoPlayerPageState {
  bool get _isAndroidMpvHdrActive =>
      _activeKernel == FiraActivePlaybackKernel.androidMpvHdr10 &&
      (_hdrSurfaces.androidMpvHdr?.isAttached ?? false);

  bool get _isPcNativeHdrAdreno =>
      _isPcNativeHdrActive &&
      (_pcNativeHdr?.attachment?.isQualcommAdreno ?? false);

  bool get _usesNativeUnderlay =>
      _isMedia3Active || _isPcNativeHdrActive || _isAndroidMpvHdrActive;

  MpvDoviBuildCapability? get _effectiveDoviBuildCapability =>
      _hdrSurfaces.doviBuildCapability ??
      _sessionController.session.backend.doviBuildCapability ??
      MpvDoviCapabilityProbe.cached;

  FiraPlaybackRoutingDecision? get _activeDoviRoutingDecision =>
      _sessionController.session.backend.routingDecision;

  DoviP5FixOutcome? get _activeDoviP5FixOutcome =>
      _sessionController.session.backend.doviP5FixOutcome;

  DoviP5MitigationTier? get _activeDoviP5MitigationTier =>
      _sessionController.session.backend.activeDoviP5MitigationTier;

  bool? get _isExperimentalDoviCompatibilityAttempt {
    final decision = _activeDoviRoutingDecision;
    if (decision == null) return null;
    if (decision.isExperimentalCompatibilityAttempt) return true;
    if (decision.doviP5Confidence != DoviP5OutputConfidence.notApplicable) {
      return false;
    }
    return null;
  }

  Future<MpvDoviBuildCapability?> _ensureDoviBuildCapability() async {
    final existing = _hdrSurfaces.doviBuildCapability;
    if (existing != null && existing.manifestPresent) return existing;
    if (!kIsWeb && Platform.isAndroid) {
      final probed = await MpvDoviCapabilityProbe.query();
      _hdrSurfaces.doviBuildCapability = probed;
      return probed;
    }
    return existing ?? MpvDoviCapabilityProbe.cached;
  }

  void _recordDoviRoutingDecision(
    FiraPlaybackRoutingDecision decision, {
    int? sessionGen,
  }) {
    if (decision.doviBuildCapability != null) {
      _hdrSurfaces.doviBuildCapability = decision.doviBuildCapability;
    }
    _sessionController.recordRoutingDecision(
      sessionGen ?? _sessionController.generation,
      decision,
    );
  }

  void _recordDoviP5FixOutcome(
    DoviP5FixOutcome? outcome, {
    int? sessionGen,
  }) {
    if (outcome?.buildCapability != null) {
      _hdrSurfaces.doviBuildCapability = outcome!.buildCapability;
    }
    _sessionController.recordDoviP5FixOutcome(
      sessionGen ?? _sessionController.generation,
      outcome,
    );
  }

  bool get _hasLiveOrTargetHdrHint {
    if (_telemetryVN.value.dolbyVisionProfile != null ||
        widget.target.dolbyVisionProfile != null) {
      return true;
    }
    final gamma =
        (_telemetryVN.value.videoGamma ?? _videoParams.gamma ?? '').toLowerCase();
    final matrix =
        (_telemetryVN.value.colorMatrix ?? _videoParams.colormatrix ?? '')
            .toLowerCase();
    if (matrix.contains('dolbyvision') ||
        gamma.contains('pq') ||
        gamma.contains('smpte2084') ||
        gamma.contains('hlg') ||
        gamma.contains('arib-std-b67')) {
      return true;
    }
    return FiraPlaybackBackendResolver.targetLooksHdrOrDolbyVision(
      title: widget.target.title,
      uri: _activeStreamUri,
      container: widget.target.container,
    );
  }

  void _initHdrSurfaceSync() {
    _hdrSurfaces.osdChromeListener = () => _syncWindowsHdrChrome();
    _hdrSurfaces.endChromeListener = () => _syncWindowsHdrChrome();
    _hdrSurfaces.errorChromeListener = () => _syncWindowsHdrChrome();
    _hdrSurfaces.pipChromeListener = () => _syncWindowsHdrChrome();
    _osdVisibleVN.addListener(_hdrSurfaces.osdChromeListener!);
    _playbackEndedVN.addListener(_hdrSurfaces.endChromeListener!);
    _playbackErrorVN.addListener(_hdrSurfaces.errorChromeListener!);
    _desktopPlatform.isPipActiveVN.addListener(_hdrSurfaces.pipChromeListener!);
  }

  void _disposeHdrSurfaceSyncListeners() {
    if (_hdrSurfaces.osdChromeListener != null) {
      _osdVisibleVN.removeListener(_hdrSurfaces.osdChromeListener!);
      _hdrSurfaces.osdChromeListener = null;
    }
    if (_hdrSurfaces.endChromeListener != null) {
      _playbackEndedVN.removeListener(_hdrSurfaces.endChromeListener!);
      _hdrSurfaces.endChromeListener = null;
    }
    if (_hdrSurfaces.errorChromeListener != null) {
      _playbackErrorVN.removeListener(_hdrSurfaces.errorChromeListener!);
      _hdrSurfaces.errorChromeListener = null;
    }
    if (_hdrSurfaces.pipChromeListener != null) {
      _desktopPlatform.isPipActiveVN.removeListener(
        _hdrSurfaces.pipChromeListener!,
      );
      _hdrSurfaces.pipChromeListener = null;
    }
  }

  WindowsHdrChromeSync _ensureWindowsChromeSync(
    PcNativeHdrSurfaceController surface,
  ) {
    final existing = _hdrSurfaces.windowsChromeSync;
    if (existing != null && identical(existing.surface, surface)) {
      return existing;
    }
    final created = WindowsHdrChromeSync(
      surface: surface,
      playerGetter: () => _teardown.isDisposed ? null : _player,
      isActive: () =>
          !_teardown.isDisposed &&
          mounted &&
          _isPcNativeHdrActive &&
          (_pcNativeHdr?.attachment?.requiresOpaqueChromeSync ?? false),
      devicePixelRatioGetter: () {
        if (!mounted) return 1.0;
        return MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
      },
    )..seedOverlayState(
        openModalCount: _hdrSurfaces.trackedOpenModalCount,
        cinemaDrawerDocked: _hdrSurfaces.trackedCinemaDrawerDocked,
        cinemaDrawerLogicalWidth: _hdrSurfaces.trackedCinemaDrawerWidth,
      );
    _hdrSurfaces.windowsChromeSync = created;
    return created;
  }

  void _scheduleWindowsHdrChromePostFrameSync() {
    if (_hdrSurfaces.postFrameChromeSyncScheduled ||
        _teardown.isDisposed ||
        !mounted ||
        !_isPcNativeHdrActive ||
        !(_pcNativeHdr?.attachment?.requiresOpaqueChromeSync ?? false)) {
      return;
    }
    _hdrSurfaces.postFrameChromeSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _hdrSurfaces.postFrameChromeSyncScheduled = false;
      if (!_teardown.isDisposed && mounted) {
        _syncWindowsHdrChrome();
      }
    });
  }

  void _syncWindowsHdrChrome({bool force = false}) {
    final sync = _hdrSurfaces.windowsChromeSync;
    if (sync == null ||
        _teardown.isDisposed ||
        !mounted ||
        !_isPcNativeHdrActive ||
        !(_pcNativeHdr?.attachment?.requiresOpaqueChromeSync ?? false)) {
      return;
    }
    var needsPostFrameRemeasure = false;
    double measureHeight(GlobalKey key, double fallback) {
      final ro = key.currentContext?.findRenderObject();
      if (ro is RenderBox && ro.hasSize && ro.size.height > 0) {
        return ro.size.height;
      }
      needsPostFrameRemeasure = true;
      return fallback;
    }

    final osdVisible =
        _osdVisibleVN.value &&
        !_locked &&
        !_discMenuInteractive &&
        !_desktopPlatform.isPipActive;
    final fullOverlay =
        _playbackEndedVN.value ||
        _playbackErrorVN.value != null ||
        _showStatsHud;
    final topPx = measureHeight(_hdrSurfaces.topOsdKey, 64.0);
    final bottomPx = measureHeight(_hdrSurfaces.bottomOsdKey, 156.0);
    if (osdVisible && needsPostFrameRemeasure) {
      _scheduleWindowsHdrChromePostFrameSync();
    }
    unawaited(
      sync.sync(
        osdVisible: osdVisible,
        isPip: _desktopPlatform.isPipActive,
        topBarLogicalPx: topPx,
        bottomBarLogicalPx: bottomPx,
        fullOverlayActive: fullOverlay,
        force: force,
      ),
    );
  }

  void _onOsdPopupMenuOpened() {
    _hideTimer?.cancel();
    if (_hdrSurfaces.trackedPopupMenuOpen) return;
    _hdrSurfaces.trackedPopupMenuOpen = true;
    _hdrSurfaces.trackedOpenModalCount++;
    final sync = _hdrSurfaces.windowsChromeSync;
    if (sync != null && _isPcNativeHdrActive) {
      unawaited(sync.onModalOpened());
    }
  }

  void _onOsdPopupMenuClosed() {
    _scheduleHideOsd();
    if (!_hdrSurfaces.trackedPopupMenuOpen) return;
    _hdrSurfaces.trackedPopupMenuOpen = false;
    if (_hdrSurfaces.trackedOpenModalCount > 0) {
      _hdrSurfaces.trackedOpenModalCount--;
    }
    final sync = _hdrSurfaces.windowsChromeSync;
    if (sync != null && _isPcNativeHdrActive) {
      unawaited(sync.onModalClosed());
    }
  }

  Future<T> _trackModalForWindowsHdr<T>(
    Future<T> modal, {
    bool isCinemaDrawer = false,
  }) {
    final width = mounted ? MediaQuery.sizeOf(context).width : 0.0;
    final dockRight = isCinemaDrawer && width >= 840.0;
    if (dockRight) {
      final drawerWidth =
          (FiraSizes.adaptiveSideSheetWidth + FiraSpacing.lg * 2)
              .clamp(352.0, (width - 120.0).clamp(352.0, 520.0));
      _hdrSurfaces.trackedCinemaDrawerDocked = true;
      _hdrSurfaces.trackedCinemaDrawerWidth = drawerWidth;
      final sync = _hdrSurfaces.windowsChromeSync;
      if (sync != null && _isPcNativeHdrActive) {
        unawaited(sync.onCinemaDrawerOpened(drawerWidth));
      }
      return modal.whenComplete(() {
        _hdrSurfaces.trackedCinemaDrawerDocked = false;
        _hdrSurfaces.trackedCinemaDrawerWidth = 0.0;
        final currentSync = _hdrSurfaces.windowsChromeSync;
        if (currentSync != null && _isPcNativeHdrActive) {
          unawaited(currentSync.onCinemaDrawerClosed());
        }
      });
    }
    _hdrSurfaces.trackedOpenModalCount++;
    final sync = _hdrSurfaces.windowsChromeSync;
    if (sync != null && _isPcNativeHdrActive) {
      unawaited(sync.onModalOpened());
    }
    return modal.whenComplete(() {
      if (_hdrSurfaces.trackedOpenModalCount > 0) {
        _hdrSurfaces.trackedOpenModalCount--;
      }
      final currentSync = _hdrSurfaces.windowsChromeSync;
      if (currentSync != null && _isPcNativeHdrActive) {
        unawaited(currentSync.onModalClosed());
      }
    });
  }

  void _maybeMirrorTransientToWindowsHdr(FiraTransientFeedback feedback) {
    final sync = _hdrSurfaces.windowsChromeSync;
    if (sync == null ||
        !_isPcNativeHdrActive ||
        !(_pcNativeHdr?.attachment?.requiresOpaqueChromeSync ?? false)) {
      return;
    }
    final sub = feedback.subtitle?.trim();
    final text = (sub != null && sub.isNotEmpty)
        ? '${feedback.label} · $sub'
        : feedback.label;
    unawaited(sync.mirrorTransientFeedback(text));
  }

  void _handleHdrLifecycleState(AppLifecycleState state) {
    final androidHdr = _hdrSurfaces.androidMpvHdr;
    if (androidHdr != null && _isAndroidMpvHdrActive) {
      unawaited(
        androidHdr.handleAppLifecycleState(
          state,
          isInPipMode: _androidPip.isInPipMode.value,
        ),
      );
    }
  }

  Future<bool> _startAndroidMpvHdr10Surface(
    PlayerEngineSettings engineSettings,
  ) async {
    if (kIsWeb || !Platform.isAndroid || _teardown.isDisposed) return false;
    await _disposeAndroidMpvHdrOnly();
    final ctrl = AndroidMpvHdrSurfaceController(
      isInPipMode: () => _androidPip.isInPipMode.value,
      onSurfaceLostFallback: (reason) {
        if (!_teardown.isDisposed &&
            mounted &&
            _activeKernel == FiraActivePlaybackKernel.androidMpvHdr10) {
          unawaited(_fallbackAndroidMpvHdr10ToTexture(reason: reason));
        }
      },
    );
    _hdrSurfaces.androidMpvHdr = ctrl;
    final ok = await ctrl.attachAndConfigureMpv(_player);
    if (!ok || _teardown.isDisposed || !mounted) {
      await _disposeAndroidMpvHdrOnly();
      return false;
    }
    _hdrSurfaces.doviBuildCapability =
        await _ensureDoviBuildCapability() ?? _hdrSurfaces.doviBuildCapability;
    _update(() => _activeKernel = FiraActivePlaybackKernel.androidMpvHdr10);
    unawaited(
      AppDiagnosticLog.instance.info(
        'Player',
        'Android Tier 2 libmpv HDR10 SurfaceView attached (vo=gpu-next, vulkan, ${_hdrSurfaces.doviBuildCapability?.statusSummary ?? 'unprobed'})',
      ),
    );
    return true;
  }

  Future<void> _verifyAndroidMpvHdr10AfterOpen({int? sessionGen}) async {
    final gen = sessionGen ?? _sessionController.generation;
    final ctrl = _hdrSurfaces.androidMpvHdr;
    if (ctrl == null ||
        !_isAndroidMpvHdrActive ||
        _teardown.isDisposed ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    final ok = await ctrl.verifyGpuNextActive(_player);
    if (!ok &&
        !_teardown.isDisposed &&
        mounted &&
        _sessionController.isCurrentGeneration(gen)) {
      await _fallbackAndroidMpvHdr10ToTexture(
        reason: 'libmpv SDR fallback (Vulkan gpu-next unavailable)',
        sessionGen: gen,
      );
    }
  }

  Future<void> _fallbackAndroidMpvHdr10ToTexture({
    required String reason,
    int? sessionGen,
  }) async {
    final gen = sessionGen ?? _sessionController.generation;
    if (_hdrSurfaces.androidMpvHdrFallbackAttempted ||
        _teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    if (_switchingKernel) {
      _hdrSurfaces.pendingAndroidMpvHdrFallbackReason ??= reason;
      return;
    }
    _hdrSurfaces.androidMpvHdrFallbackAttempted = true;
    unawaited(AppDiagnosticLog.instance.warn('Player', reason));
    await _switchPlaybackKernelLive(
      FiraActivePlaybackKernel.libmpvTexture,
      reason: 'libmpv SDR',
    );
  }

  FiraPlaybackTarget _buildResumeTargetForUri(
    String uri,
    Duration pos, {
    List<FiraExternalSubtitle>? externalSubtitles,
    PlaybackDeliveryContext? deliveryContext,
  }) {
    final currentDelivery =
        deliveryContext ?? _sessionController.session.deliveryContext;
    final nextDelivery = currentDelivery.copyWith(
      proxyStreamUri: currentDelivery.viaProxy ? uri : currentDelivery.proxyStreamUri,
    );
    return FiraPlaybackTarget(
      itemId: widget.target.itemId, itemUid: widget.target.itemUid, title: widget.target.title,
      subtitle: widget.target.subtitle, uri: uri, viaProxy: widget.target.viaProxy,
      container: widget.target.container, sizeBytes: widget.target.sizeBytes,
      resumePositionMs: pos.inMilliseconds, durationMs: widget.target.durationMs,
      externalSubtitles: externalSubtitles ?? _mergedExternalSubtitles,
      profileId: widget.target.profileId, fileId: widget.target.fileId,
      dolbyVisionProfile: widget.target.dolbyVisionProfile,
      dolbyVisionCompatId: widget.target.dolbyVisionCompatId,
      deliveryContext: nextDelivery,
    );
  }

  FiraPlaybackTarget _buildActiveResumeTarget(Duration pos) =>
      _buildResumeTargetForUri(_activeStreamUri, pos);

  Future<void> _disposeNativeBackends() {
    final existing = _hdrSurfaces.nativeBackendsDisposeInFlight;
    final hasAnyActive =
        _androidMedia3 != null ||
        _hdrSurfaces.androidMpvHdr != null ||
        _pcNativeHdr != null;
    if (existing != null) {
      if (!hasAnyActive) return existing;
      return existing.whenComplete(_disposeNativeBackends);
    }
    final capturedPlayer = _player;
    late final Future<void> op;
    op = () async {
      try {
        await _disposeAndroidMedia3Only();
        await _disposeAndroidMpvHdrOnly();
        _hdrSurfaces.windowsChromeSync?.reset();
        final pcHdr = _pcNativeHdr;
        _pcNativeHdr = null;
        if (pcHdr != null) {
          await pcHdr.detachFromPlayer(capturedPlayer);
        }
      } finally {
        if (identical(_hdrSurfaces.nativeBackendsDisposeInFlight, op)) {
          _hdrSurfaces.nativeBackendsDisposeInFlight = null;
        }
      }
    }();
    _hdrSurfaces.nativeBackendsDisposeInFlight = op;
    return op;
  }

  Future<void> _disposeAndroidMpvHdrOnly() async {
    final ctrl = _hdrSurfaces.androidMpvHdr;
    _hdrSurfaces.androidMpvHdr = null;
    if (ctrl != null) {
      await ctrl.dispose();
    }
  }

  void _cancelLibmpvSubsForRecreate() {
    final unobserve = _unobserveDiscMenuActive;
    _unobserveDiscMenuActive = null;
    if (unobserve != null) unawaited(unobserve());
    final unobserveHw = _unobserveHwdecCurrent;
    _unobserveHwdecCurrent = null;
    if (unobserveHw != null) unawaited(unobserveHw());
    for (final s in _subs) {
      try { unawaited(s.cancel()); } catch (_) {}
    }
    _subs.clear();
  }

  void _bindLibmpvStreams() {
    final boundPlayer = _player;
    bool isStalePlayer() =>
        _teardown.isDisposed || _isMedia3Active || !identical(boundPlayer, _player);

    _subs.add(boundPlayer.stream.position.listen((pos) {
      if (!isStalePlayer()) _onPositionUpdate(pos);
    }));
    _subs.add(boundPlayer.stream.duration.listen((v) {
      if (isStalePlayer()) return;
      _durationVN.value = v;
      if (v > Duration.zero) _libmpvBackend.notifyPrepared();
      _syncPlatformMediaSession(force: true, duration: v);
      if (_discMenuInteractive && !_discMenuActiveProp) {
        _maybeAutoExitDiscMenuOnDuration(v);
      }
      if (_chapters.isNotEmpty ||
          _persistedIntros.isNotEmpty ||
          _seriesSkipPref.hasCustomWindow) {
        _syncSkipSegmentsIfChanged(v);
      }
    }));
    _subs.add(boundPlayer.stream.buffer.listen((v) {
      if (!isStalePlayer()) _bufferVN.value = v;
    }));
    _subs.add(boundPlayer.stream.log.listen((log) {
      if (!isStalePlayer()) _handlePlayerLogForBluray(log);
    }));
    _subs.add(boundPlayer.stream.error.listen((err) {
      if (!isStalePlayer()) _handleMpvStreamError(err);
    }));
    _subs.add(boundPlayer.stream.buffering.listen((v) {
      if (!isStalePlayer()) {
        _onResilienceBufferingChanged(v, isMedia3: false);
      }
    }));
    _subs.add(boundPlayer.stream.completed.listen((done) {
      if (done &&
          mounted &&
          !isStalePlayer() &&
          !_playbackEndedVN.value &&
          !_sleepTimer.handleEpisodeCompleted()) {
        _handlePlaybackCompleted();
      }
    }));

    void onUi<T>(Stream<T> stream, void Function(T value) apply) =>
        _subs.add(stream.listen((v) {
          if (mounted && !isStalePlayer()) {
            _update(() => apply(v));
          }
        }));

    _subs.add(boundPlayer.stream.playing.listen((v) {
      if (isStalePlayer()) return;
      final wasPlaying = _playing;
      _playing = v;
      _playingVN.value = v;
      _libmpvBackend.notifyPlaying(v);
      FiraWakelock.setKeepScreenOn(v);
      _syncAlwaysOnTopPlaybackV042(v);
      if (v && !wasPlaying && _osdVisibleVN.value) _scheduleHideOsd();
      if (!_switchingKernel) _desiredPlaying = v;
      if (v && _playbackEndedVN.value) _playbackEndedVN.value = false;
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
    }));
    onUi(boundPlayer.stream.tracks, (nextTracks) {
      if (hasRealMediaTracks(nextTracks)) _libmpvBackend.notifyPrepared();
      _handleLibmpvTracksEvent(nextTracks);
    });
    onUi(boundPlayer.stream.track, (v) => _activeTrack = v);
    onUi(boundPlayer.stream.width, (v) {
      _videoWidth = v;
      if (v != null && v > 0 && (_videoHeight ?? 0) > 0) {
        _libmpvBackend.notifyFirstFrame(width: v, height: _videoHeight!);
      }
      if (_shaderPreset != FiraShaderPreset.off ||
          _hasActiveCustomShaderChainV042) {
        unawaited(_applyShaderPreset());
      }
      if (v != null && v > 0) _syncAndroidAutoPip();
      if (v != null && v > 0 && !_startupBadgeShown) {
        _startupBadgeShown = true;
        final gen = _sessionController.generation;
        unawaited(
          recordFirstFrameRenderSnapshot(_player, _videoParams, v, _videoHeight),
        );
        if (!_initialVideoProbeRan) {
          _initialVideoProbeRan = true;
          unawaited(_maybeApplyAndroidDolbyVisionProfile5Fix(sessionGen: gen));
        }
        unawaited(
          Future<void>.delayed(
            const Duration(milliseconds: 650),
            () => _refreshStartupFormatBadges(sessionGen: gen),
          ),
        );
        unawaited(
          Future<void>.delayed(
            const Duration(milliseconds: 500),
            () => _maybeApplyAutoFrameRate(sessionGen: gen),
          ),
        );
      }
    });
    onUi(boundPlayer.stream.height, (v) {
      _videoHeight = v;
      if (v != null && v > 0 && (_videoWidth ?? 0) > 0) {
        _libmpvBackend.notifyFirstFrame(width: _videoWidth!, height: v);
      }
      if (v != null && v > 0) _syncAndroidAutoPip();
    });
    onUi(boundPlayer.stream.videoParams, (v) {
      _videoParams = v;
      if (_isPcNativeHdrActive && _pcNativeHdr?.attachment?.isRenderApi == true) {
        unawaited(_configureDesktopRenderApiHdrForCurrentVideo());
      }
    });
    _subs.add(boundPlayer.stream.volume.listen((v) {
      if (!isStalePlayer() &&
          _dragMode != FiraDragGestureMode.volume &&
          !_usesAndroidHardwareVolume) {
        _volume = v.clamp(0.0, 200.0);
        _volumeVN.value = _volume;
      }
    }));
  }

  Future<bool> _switchToAndroidMpvHdr10Live({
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
    final ok = await _startAndroidMpvHdr10Surface(engineSettings);
    if (isStale()) return false;
    if (!ok) {
      await _recreateLibmpvPlayerForKernelSwitch(
        engineSettings,
        attachTextureController: true,
      );
      return false;
    }
    _libmpvBackend.kernel = FiraActivePlaybackKernel.androidMpvHdr10;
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
      preserveNativeHdrSurfaceProps: true,
    );
    if (isStale()) return true;
    unawaited(
      _reapplyLibmpvPlaybackStateAfterOpen(
        engineSettings,
        restoreDelaysAndVolume: true,
        sessionGen: sessionGen,
      ),
    );
    _hdrSurfaces.pendingAndroidMpvHdrVerify = true;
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
          label: reason ?? 'libmpv · HDR10',
          accentColor: FiraPalette.darkFlameGold,
        ),
      );
    }
    return true;
  }

  /// Replaces `_player` cleanly when switching between `libmpvTexture` and
  /// `androidMpvHdr10` or macOS/Linux `render_api` so `VideoController` never
  /// collides with a native `SurfaceView` `wid` or `mpv_render_context`, and
  /// immediately rebinds [_externalSubtitleRegistry] to the fresh [Player]
  /// instance so `sub-add` is never skipped (Review #1).
  Future<bool> _recreateLibmpvPlayerForKernelSwitch(
    PlayerEngineSettings engineSettings, {
    required bool attachTextureController,
  }) async {
    if (_teardown.isDisposed || !mounted) return false;
    final oldPlayer = _player;
    _cancelLibmpvSubsForRecreate();
    _controller = null;
    final nextPlayer = Player(
      configuration: MpvEngineConfigurator.createPlayerConfiguration(
        engineSettings,
      ),
    );
    if (_teardown.isDisposed || !mounted) {
      try {
        await nextPlayer.dispose();
      } catch (_) {}
      return false;
    }
    _player = nextPlayer;
    _externalSubtitleRegistry.resetForNewPlayer(player: nextPlayer);
    _hdrSurfaces.switchableControl?.replacePlayer(nextPlayer);
    _hdrSurfaces.playerGenerationVN.value++;
    _bindLibmpvStreams();
    if (attachTextureController) {
      _ensureTextureVideoController(engineSettings);
    }
    try {
      await oldPlayer.pause();
      await oldPlayer.stop();
      await oldPlayer.dispose();
    } catch (_) {}
    if (_teardown.isDisposed || !mounted) {
      _cancelLibmpvSubsForRecreate();
      _controller = null;
      try {
        await nextPlayer.pause();
        await nextPlayer.stop();
        await nextPlayer.dispose();
      } catch (_) {}
      return false;
    }
    return true;
  }
}
