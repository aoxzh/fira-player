// v0.4.2 unified player wiring (WS-1 Video DSP/Record/Media3 Shot, WS-2 Bookmarks/A-B/Editions/AlwaysOnTop,
// WS-3 Subtitle Line Nav/Encoding/Dual-Sub, WS-4 Desktop Audio Devices/Channel/Pitch, WS-5 Drop Subtitles/Mouse/Cast).

part of 'video_player_page.dart';

class _V042PlayerState {
  double sharpen = 0.0;
  FiraVideoCropPreset cropPreset = FiraVideoCropPreset.none;
  FiraVideoPanState videoPan = const FiraVideoPanState();
  FiraDeinterlaceMode deinterlaceMode = FiraDeinterlaceMode.auto;
  FiraMedia3DspPolicyResult? media3DspNotice;
  final MpvStreamRecorder streamRecorder = MpvStreamRecorder();

  FiraBookmarkRepository? bookmarkRepo;
  int? resolvedProfileId;
  List<FiraVideoBookmark> bookmarks = const [];
  List<FiraMediaEdition> editions = const [];
  late DesktopAlwaysOnTopController alwaysOnTop;
  final ValueNotifier<FiraProxyDiagnostics?> proxyDiagnosticsVN =
      ValueNotifier<FiraProxyDiagnostics?>(null);
  final ValueNotifier<double> zoomVN = ValueNotifier<double>(1.0);
  final ValueNotifier<bool> pointerOverOsdVN = ValueNotifier<bool>(false);
  VoidCallback? osdVisibilityCleanupListener;

  FiraSubtitleEncoding subtitleEncoding = FiraSubtitleEncoding.auto;
  FiraSecondarySubAssOverride secondarySubAssOverride =
      FiraSecondarySubAssOverride.no;

  List<FiraAudioDevice> audioOutputDevices = const [];
  String activeAudioOutputDevice = FiraAudioDevice.autoDeviceName;

  FiraActivePlayerSubtitleHandler? subtitleDropHandler;
  ProviderSubscription<FiraCustomShaderChain>? customShaderChainSub;
  ProviderSubscription<bool>? shaderStudioEnabledSub;

  Timer? doviGpuNextVerifyTimer;
  bool? pgsDecoderSupported;
  bool doviGpuNextFallbackVerified = false;
}

extension _VideoPlayerV042 on _VideoPlayerPageState {
  static const String _kProxyStatsQueryPrefix =
      '__fira_query__:playback:proxy_stats:';
  static const String _kReleaseProxyTokenCmd =
      '__fira_cmd__:playback:release_token';

  int get _effectiveProfileId {
    final explicit = widget.target.profileId;
    if (explicit != null && explicit > 0) return explicit;
    return _v042.resolvedProfileId ?? 1;
  }

  void _initV042Session() {
    _v042.alwaysOnTop =
        widget.alwaysOnTopController ?? DesktopAlwaysOnTopController();
    _v042.osdVisibilityCleanupListener = () {
      if (!_osdVisibleVN.value) {
        _pointerOverOsd = false;
        _v042.pointerOverOsdVN.value = false;
      }
    };
    _osdVisibleVN.addListener(_v042.osdVisibilityCleanupListener!);
    _v042.bookmarkRepo = FiraBookmarkRepository(core: _core);
    unawaited(_loadPersistedVideoEqV042());
    unawaited(_loadPersistedSubtitleEncodingV042());
    unawaited(_resolveActiveProfileIdAndLoadBookmarksV042());
    _registerActiveSubtitleDropHandler();
    _v042.customShaderChainSub = ref.listenManual<FiraCustomShaderChain>(
      customShaderChainProvider,
      (_, _) {
        if (mounted && !_teardown.isDisposed && !_isMedia3Active) {
          unawaited(_applyActiveShadersV042());
        }
      },
    );
    _v042.shaderStudioEnabledSub = ref.listenManual<bool>(
      officialShaderStudioPluginProvider,
      (_, _) {
        if (mounted && !_teardown.isDisposed && !_isMedia3Active) {
          unawaited(_applyActiveShadersV042());
        }
      },
    );
  }

  bool get _hasActiveCustomShaderChainV042 =>
      ref.read(officialShaderStudioPluginProvider) &&
      ref.read(customShaderChainProvider).isActive;

  Future<void> _applyActiveShadersV042({String? customPath}) {
    if (customPath == null && _hasActiveCustomShaderChainV042) {
      final chain = ref.read(customShaderChainProvider);
      return FiraShaderManager.applyCustomShaderChain(
        _player,
        shaderPaths: chain.shaderPaths,
        onlySub4k: chain.onlySub4k,
        videoWidth: _videoWidth,
        videoHeight: _videoHeight,
      );
    }
    return FiraShaderManager.applyToPlayer(
      _player,
      preset: _shaderPreset,
      onlySub4k: _shaderOnlySub4k,
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
      customShaderPath: customPath,
    );
  }

  void _openShaderStudioSheetV042() => _openModalWithOsdHold(
    showShaderStudioSheet(context).whenComplete(() {
      if (mounted && !_teardown.isDisposed && !_isMedia3Active) {
        unawaited(_applyActiveShadersV042());
      }
    }),
  );

  Future<void> _resolveActiveProfileIdAndLoadBookmarksV042() async {
    final explicit = widget.target.profileId;
    if (explicit == null || explicit <= 0) {
      try {
        final active = await _core.getActiveProfile();
        if (mounted && !_teardown.isDisposed && active.id > 0) {
          _v042.resolvedProfileId = active.id;
        }
      } catch (_) {
        _v042.resolvedProfileId ??= 1;
      }
    } else {
      _v042.resolvedProfileId = explicit;
    }
    await _loadBookmarksV042();
  }

  void _disposeV042Session({required bool handoff}) {
    _v042.doviGpuNextVerifyTimer?.cancel();
    _v042.doviGpuNextVerifyTimer = null;
    final osdListener = _v042.osdVisibilityCleanupListener;
    _v042.osdVisibilityCleanupListener = null;
    if (osdListener != null) {
      _osdVisibleVN.removeListener(osdListener);
    }
    _v042.customShaderChainSub?.close();
    _v042.customShaderChainSub = null;
    _v042.shaderStudioEnabledSub?.close();
    _v042.shaderStudioEnabledSub = null;
    final dropHandler = _v042.subtitleDropHandler;
    _v042.subtitleDropHandler = null;
    if (dropHandler != null) {
      FileDropListener.instance.unregisterActivePlayerSubtitleHandler(
        dropHandler,
      );
    }
    if (_v042.streamRecorder.isRecording) {
      unawaited(_v042.streamRecorder.stop(_player));
    }
    _v042.streamRecorder.dispose();
    _v042.proxyDiagnosticsVN.dispose();
    _v042.zoomVN.dispose();
    _v042.pointerOverOsdVN.dispose();
    if (!handoff) {
      unawaited(_v042.alwaysOnTop.restoreIfNeeded());
      final delivery = _sessionController.session.deliveryContext;
      final proxyReleaseUri = delivery.releasableProxyUri ??
          ((widget.target.viaProxy &&
                  _activeStreamUri.startsWith('http://127.0.0.1:'))
              ? _activeStreamUri
              : null);
      if (proxyReleaseUri != null && proxyReleaseUri.isNotEmpty) {
        unawaited(_core.setSetting(_kReleaseProxyTokenCmd, proxyReleaseUri));
      }
    }
  }

  Future<void> _refreshProxyDiagnosticsV042({int? sessionGen}) async {
    final gen = sessionGen ?? _sessionController.generation;
    if (!mounted ||
        _teardown.isDisposed ||
        !_showStatsHud ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    final delivery = _sessionController.session.deliveryContext;
    if (!delivery.viaProxy &&
        !widget.target.viaProxy &&
        !_activeStreamUri.startsWith('http://127.0.0.1:')) {
      if (_v042.proxyDiagnosticsVN.value != null) {
        _v042.proxyDiagnosticsVN.value = null;
      }
      return;
    }
    try {
      final raw = await _core.getSetting(
        '$_kProxyStatsQueryPrefix$_activeStreamUri',
      );
      if (!mounted ||
          _teardown.isDisposed ||
          !_showStatsHud ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      _v042.proxyDiagnosticsVN.value = FiraProxyDiagnostics.tryFromJson(raw);
    } catch (_) {}
  }

  Future<void> _loadPersistedVideoEqV042() async {
    final persisted = await FiraPersistedVideoEq.load(_core);
    if (!mounted || _teardown.isDisposed) return;
    if (!persisted.isDefault) {
      _update(() {
        _videoEq = persisted.eq;
        _v042.sharpen = persisted.sharpen;
      });
      if (!_isMedia3Active) {
        unawaited(
          MpvEngineConfigurator.applyVideoDspSnapshot(
            _player,
            videoEq: persisted.eq,
            sharpen: persisted.sharpen,
          ),
        );
      }
    }
  }

  Future<void> _loadPersistedSubtitleEncodingV042() async {
    try {
      final raw = await _core.getSetting(kSubtitleEncodingSettingKey);
      final enc = FiraSubtitleEncoding.fromCodepage(raw);
      if (!mounted || _teardown.isDisposed) return;
      _update(() => _v042.subtitleEncoding = enc);
      if (!_isMedia3Active && enc != FiraSubtitleEncoding.auto) {
        unawaited(applyMpvSubtitleEncoding(_player, enc));
      }
    } catch (_) {}
  }

  Future<void> _loadBookmarksV042() async {
    final repo = _v042.bookmarkRepo;
    if (repo == null || _teardown.isDisposed) return;
    final list = await repo.listBookmarks(
      itemUid: widget.target.itemUid,
      profileId: _effectiveProfileId,
    );
    if (!mounted || _teardown.isDisposed) return;
    _update(() => _v042.bookmarks = list);
  }

  void _registerActiveSubtitleDropHandler() {
    FutureOr<bool> handler(List<String> subtitlePaths) {
      if (_teardown.isDisposed || !mounted || subtitlePaths.isEmpty) {
        return false;
      }
      unawaited(_mountDroppedSubtitlesV042(subtitlePaths));
      return true;
    }

    _v042.subtitleDropHandler = handler;
    FileDropListener.instance.registerActivePlayerSubtitleHandler(handler);
  }

  Future<void> _mountDroppedSubtitlesV042(List<String> paths) async {
    final added = <FiraExternalSubtitle>[];
    for (final raw in paths) {
      final clean = raw.trim();
      if (clean.isEmpty) continue;
      final name = clean.split(RegExp(r'[/\\]')).last;
      final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
      added.add(
        FiraExternalSubtitle(uri: clean, title: name, format: ext),
      );
    }
    if (added.isEmpty || !mounted || _teardown.isDisposed) return;
    _update(() {
      _sidecarSubs = [
        ...added,
        for (final existing in _sidecarSubs)
          if (!added.any(
            (a) => a.uri.toLowerCase() == existing.uri.toLowerCase(),
          ))
            existing,
      ];
    });
    final first = added.first;
    await _selectSubtitleTrack(
      SubtitleTrack.uri(first.uri, title: first.title),
    );
    if (!_isMedia3Active) {
      unawaited(_preRegisterExternalSubtitlesOnMpv());
    }
    if (mounted && !_teardown.isDisposed) {
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.subtitles_rounded,
          label: first.title,
          accentColor: FiraPalette.darkCinemaCyan,
        ),
      );
    }
  }

  Future<void> _onV042MediaOpened({
    required bool isMedia3,
    int? sessionGen,
  }) async {
    final gen = sessionGen ?? _sessionController.generation;
    if (_teardown.isDisposed ||
        !mounted ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    final settings = ref.read(playerEngineSettingsProvider);
    if (isMedia3) {
      await _syncMedia3AudioSettingsV042(settings);
      await _androidMedia3?.queryCapabilities();
      if (!_sessionController.isCurrentGeneration(gen)) return;
      if (!_videoTransform.isIdentity) {
        final mirror = resolveMedia3EffectiveMirror(_videoTransform);
        await _androidMedia3?.setVideoMirror(
          horizontal: mirror.horizontal,
          vertical: mirror.vertical,
        );
      }
      if (!_v042.videoPan.isCentered) {
        await _androidMedia3?.setVideoPan(
          panX: _v042.videoPan.panX,
          panY: _v042.videoPan.panY,
        );
      }
      return;
    }

    _v042.media3DspNotice = null;
    await MpvEngineConfigurator.applyVideoDspSnapshot(
      _player,
      transform: _videoTransform,
      zoom: _videoZoom,
      pan: _v042.videoPan,
      cropPreset: _v042.cropPreset,
      videoEq: _videoEq,
      sharpen: _v042.sharpen,
      deinterlaceMode: _v042.deinterlaceMode,
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
    );
    if (!_sessionController.isCurrentGeneration(gen)) return;
    if (_v042.subtitleEncoding != FiraSubtitleEncoding.auto) {
      await applyMpvSubtitleEncoding(_player, _v042.subtitleEncoding);
    }
    if (_abRepeat.hasA) {
      await MpvProControls.applyMpvAbLoop(
        _player,
        _abRepeat.pointA,
        _abRepeat.pointB,
      );
    }
    unawaited(_probePgsDecoderSupportOnce());
    unawaited(_refreshMpvEditionsDelayedV042(sessionGen: gen));
    if (MpvAudioDeviceController.isDesktopSupported()) {
      unawaited(_refreshDesktopAudioDevicesV042());
    }
  }

  Future<void> _syncMedia3AudioSettingsV042(
    PlayerEngineSettings settings,
  ) async {
    if (!_isMedia3Active || _androidMedia3 == null) return;
    await _androidMedia3!.setAudioChannelMode(settings.audioChannelMode);
    await _androidMedia3!.setAudioPitchCorrection(
      settings.audioPitchCorrection,
    );
  }

  Future<void> _refreshMpvEditionsDelayedV042({int? sessionGen}) async {
    final gen = sessionGen ?? _sessionController.generation;
    await Future<void>.delayed(const Duration(milliseconds: 950));
    if (!mounted ||
        _teardown.isDisposed ||
        _isMedia3Active ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    final list = await MpvEditionController.queryEditions(_player);
    if (mounted &&
        !_teardown.isDisposed &&
        _sessionController.isCurrentGeneration(gen) &&
        list.length > 1) {
      _update(() => _v042.editions = list);
    }
  }

  Future<void> _selectMpvEditionV042(int editionId) async {
    if (_isMedia3Active || _teardown.isDisposed) return;
    await MpvEditionController.setEdition(_player, editionId);
    final updated = await MpvEditionController.queryEditions(_player);
    if (mounted && !_teardown.isDisposed) {
      _update(() => _v042.editions = updated);
    }
  }

  Future<void> _refreshDesktopAudioDevicesV042() async {
    if (!MpvAudioDeviceController.isDesktopSupported() ||
        _teardown.isDisposed ||
        _isMedia3Active) {
      return;
    }
    final snap = await MpvAudioDeviceController.queryDevices(_player);
    if (!mounted || _teardown.isDisposed) return;
    _update(() {
      _v042.audioOutputDevices = snap.devices;
      _v042.activeAudioOutputDevice = snap.activeDeviceName;
    });
  }

  Future<void> _selectDesktopAudioDeviceV042(String deviceName) async {
    if (!MpvAudioDeviceController.isDesktopSupported() ||
        _teardown.isDisposed ||
        _isMedia3Active) {
      return;
    }
    final ok = await MpvAudioDeviceController.setAudioDevice(
      _player,
      deviceName,
    );
    if (!ok || !mounted || _teardown.isDisposed) return;
    _update(() => _v042.activeAudioOutputDevice = deviceName);
  }

  Future<bool> _evaluateAndHandleMedia3DspV042({
    PlayerVideoTransform? transform,
    FiraVideoEqState? videoEq,
    double? sharpen,
    FiraVideoCropPreset? cropPreset,
  }) async {
    if (!_isMedia3Active || _androidMedia3 == null) return false;
    final mode = ref.read(playerEngineSettingsProvider).playbackBackendMode;
    final policy = _androidMedia3!.evaluateDspPolicy(
      backendMode: mode,
      transform: transform ?? _videoTransform,
      videoEq: videoEq ?? _videoEq,
      sharpen: sharpen ?? _v042.sharpen,
      cropPreset: cropPreset ?? _v042.cropPreset,
    );
    switch (policy.action) {
      case FiraMedia3DspAction.applyNative:
        _update(() => _v042.media3DspNotice = null);
        final mirror = resolveMedia3EffectiveMirror(
          transform ?? _videoTransform,
        );
        await _androidMedia3!.setVideoMirror(
          horizontal: mirror.horizontal,
          vertical: mirror.vertical,
        );
        return true;
      case FiraMedia3DspAction.fallbackToLibmpv:
        _update(() => _v042.media3DspNotice = null);
        await _switchPlaybackKernelLive(
          FiraActivePlaybackKernel.libmpvTexture,
          reason: 'Video DSP · libmpv',
        );
        return true;
      case FiraMedia3DspAction.showHdrPassthroughNotice:
        _update(() => _v042.media3DspNotice = policy);
        if (mounted) {
          _showTransient(
            FiraTransientFeedback(
              icon: Icons.hdr_on_rounded,
              label: policy.localizedNotice(Localizations.localeOf(context)),
              accentColor: FiraPalette.darkFlameGold,
            ),
            duration: const Duration(milliseconds: 2200),
          );
        }
        return true;
    }
  }

  void _applyVideoTransformV042(PlayerVideoTransform next) {
    _update(() => _videoTransform = next);
    if (_isMedia3Active) {
      unawaited(_evaluateAndHandleMedia3DspV042(transform: next));
    } else {
      unawaited(MpvEngineConfigurator.applyVideoTransform(_player, next));
    }
  }

  void _rotateVideo90V042() {
    final next = _videoTransform.rotateNext();
    _applyVideoTransformV042(next);
    _showTransient(
      FiraTransientFeedback(
        icon: Icons.rotate_right_rounded,
        label: '${next.rotationDegrees}°',
        accentColor: FiraPalette.darkCinemaCyan,
      ),
    );
  }

  void _applyVideoEqAndPersistV042(FiraVideoEqState eq) {
    _update(() => _videoEq = eq);
    unawaited(
      FiraPersistedVideoEq(eq: eq, sharpen: _v042.sharpen).save(_core),
    );
    if (_isMedia3Active) {
      unawaited(_evaluateAndHandleMedia3DspV042(videoEq: eq));
    } else {
      unawaited(MpvEngineConfigurator.applyVideoEq(_player, eq));
    }
  }

  void _applyVideoSharpenV042(double sharpen) {
    final clamped = clampVideoSharpen(sharpen);
    _update(() => _v042.sharpen = clamped);
    unawaited(
      FiraPersistedVideoEq(eq: _videoEq, sharpen: clamped).save(_core),
    );
    if (_isMedia3Active) {
      unawaited(_evaluateAndHandleMedia3DspV042(sharpen: clamped));
    } else {
      unawaited(MpvEngineConfigurator.setVideoSharpen(_player, clamped));
    }
  }

  void _applyVideoCropV042(FiraVideoCropPreset crop) {
    _update(() => _v042.cropPreset = crop);
    if (_isMedia3Active) {
      unawaited(_evaluateAndHandleMedia3DspV042(cropPreset: crop));
    } else {
      unawaited(
        MpvEngineConfigurator.setVideoCrop(
          _player,
          crop,
          videoWidth: _videoWidth,
          videoHeight: _videoHeight,
        ),
      );
    }
  }

  void _applyDeinterlaceV042(FiraDeinterlaceMode mode) {
    _update(() => _v042.deinterlaceMode = mode);
    if (!_isMedia3Active) {
      unawaited(MpvEngineConfigurator.setDeinterlaceMode(_player, mode));
    }
  }

  void _applyVideoPanV042(FiraVideoPanState next, {bool notifyPage = true}) {
    if (notifyPage) {
      _update(() => _v042.videoPan = next);
    } else {
      _v042.videoPan = next;
    }
    if (_isMedia3Active) {
      unawaited(
        _androidMedia3?.setVideoPan(panX: next.panX, panY: next.panY) ??
            Future<void>.value(),
      );
    } else {
      unawaited(MpvEngineConfigurator.setVideoPan(_player, next));
    }
  }

  void _handlePanViewportDragV042(Offset delta, Size viewportSize) {
    if (!FiraVideoPanState.canPanAtZoom(_videoZoom)) return;
    final next = _v042.videoPan.applyViewportDrag(
      delta: delta,
      viewportSize: viewportSize,
      zoom: _videoZoom,
    );
    _applyVideoPanV042(next, notifyPage: false);
  }

  void _handlePanStepHotkeyV042(Offset dir) {
    FiraVideoPanState next = _v042.videoPan;
    if (dir.dx < 0) next = next.panLeft();
    if (dir.dx > 0) next = next.panRight();
    if (dir.dy < 0) next = next.panUp();
    if (dir.dy > 0) next = next.panDown();
    _applyVideoPanV042(next);
  }

  void _resetVideoPanV042() {
    _applyVideoPanV042(const FiraVideoPanState());
  }

  Future<void> _toggleStreamRecordingV042() async {
    if (_isMedia3Active) {
      final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.fiber_manual_record_rounded,
          label: zh ? '请切换至 libmpv 以使用无损录屏' : 'Switch to libmpv to record clips',
          accentColor: FiraPalette.darkFlameGold,
        ),
      );
      return;
    }
    final res = await _v042.streamRecorder.toggle(
      _player,
      title: widget.target.title,
      container: widget.target.container,
    );
    if (!mounted || _teardown.isDisposed) return;
    _update(() {});
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    if (!res.started && res.path == null) {
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.error_outline_rounded,
          label: zh ? '录屏启动失败' : 'Recording Failed',
          accentColor: FiraPalette.darkFlameGold,
        ),
      );
      return;
    }
    final fileName = res.path?.split(RegExp(r'[/\\]')).last;
    _showTransient(
      FiraTransientFeedback(
        icon: res.started
            ? Icons.fiber_manual_record_rounded
            : Icons.stop_circle_rounded,
        label: res.started
            ? (zh ? '开始无损录制' : 'Recording Started')
            : (zh ? '录屏已保存' : 'Clip Saved'),
        subtitle: fileName,
        accentColor: res.started
            ? FiraPalette.darkAccent
            : FiraPalette.darkCinemaCyan,
      ),
    );
  }

  void _setAbPointAV042() {
    final next = _abRepeat.setA(_positionVN.value);
    _update(() => _abRepeat = next);
    if (!_isMedia3Active) {
      unawaited(MpvProControls.applyMpvAbLoop(_player, next.pointA, next.pointB));
    }
  }

  void _setAbPointBV042() {
    final next = _abRepeat.setB(_positionVN.value);
    _update(() => _abRepeat = next);
    if (!_isMedia3Active) {
      unawaited(MpvProControls.applyMpvAbLoop(_player, next.pointA, next.pointB));
    }
  }

  void _clearAbLoopV042() {
    final next = _abRepeat.clear();
    _update(() => _abRepeat = next);
    if (!_isMedia3Active) {
      unawaited(MpvProControls.applyMpvAbLoop(_player, null, null));
    }
  }

  void _cycleAbLoopV042() {
    if (!_abRepeat.hasA) {
      _setAbPointAV042();
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.repeat_rounded,
          label: 'A: ${formatPlayerDuration(_positionVN.value)}',
          accentColor: FiraPalette.darkFlameGold,
        ),
      );
    } else if (!_abRepeat.isActive) {
      _setAbPointBV042();
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.repeat_on_rounded,
          label: 'A-B: ${formatPlayerDuration(_abRepeat.pointA!)}–${formatPlayerDuration(_positionVN.value)}',
          accentColor: FiraPalette.darkFlameGold,
        ),
      );
    } else {
      _clearAbLoopV042();
      _showTransient(
        const FiraTransientFeedback(
          icon: Icons.repeat_rounded,
          label: 'A-B Off',
          accentColor: FiraPalette.darkCinemaCyan,
        ),
      );
    }
  }

  void _openBookmarksSheetV042() {
    final repo = _v042.bookmarkRepo;
    if (repo == null) return;
    _openModalWithOsdHold(
      showPlayerBookmarksSheet(
        context,
        itemUid: widget.target.itemUid,
        profileId: _effectiveProfileId,
        currentPosition: _positionVN.value,
        repository: repo,
        initialBookmarks: _v042.bookmarks,
        onJumpTo: (pos) => unawaited(_backendSeek(pos)),
        onBookmarksChanged: (next) => _update(() => _v042.bookmarks = next),
      ),
    );
  }

  Future<void> _toggleAlwaysOnTopV042() async {
    if (!_v042.alwaysOnTop.isSupported) return;
    final pinned = await _v042.alwaysOnTop.togglePin();
    if (!mounted || _teardown.isDisposed) return;
    _update(() {});
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    _showTransient(
      FiraTransientFeedback(
        icon: pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        label: pinned
            ? (zh ? '窗口已置顶' : 'Always on Top')
            : (zh ? '已取消置顶' : 'Unpinned'),
        accentColor: FiraPalette.darkCinemaCyan,
      ),
    );
  }

  void _syncAlwaysOnTopPlaybackV042(bool playing) {
    if (_v042.alwaysOnTop.isSupported) {
      unawaited(_v042.alwaysOnTop.syncPlaybackState(isPlaying: playing));
    }
  }

  Future<void> _seekRelativeSubtitleLineV042(int delta) async {
    if (_teardown.isDisposed) return;
    await const FiraSubtitleLineNavigator().seekRelative(
      player: _player,
      delta: delta,
      isMedia3: _isMedia3Active,
      currentPosition: _positionVN.value,
      onFallbackSeek: _backendSeek,
    );
  }

  Future<void> _setSubtitleEncodingV042(FiraSubtitleEncoding enc) async {
    _update(() => _v042.subtitleEncoding = enc);
    try {
      await _core.setSetting(kSubtitleEncodingSettingKey, enc.mpvCodepage);
    } catch (_) {}
    if (!_isMedia3Active) {
      await applyMpvSubtitleEncoding(_player, enc);
    }
  }

  Future<void> _setSecondarySubAssOverrideV042(
    FiraSecondarySubAssOverride mode,
  ) async {
    _update(() => _v042.secondarySubAssOverride = mode);
    if (!_isMedia3Active) {
      await DualSubtitleMpvControls.setSecondaryAssOverride(_player, mode);
    }
  }

  void _switchMedia3ToLibmpvV042() {
    if (!_isMedia3Active) return;
    unawaited(
      _switchPlaybackKernelLive(
        FiraActivePlaybackKernel.libmpvTexture,
        reason: 'libmpv',
      ),
    );
  }

  void _adjustAudioDelayByV042(double deltaSec) {
    final next = ((_audioDelaySec + deltaSec) * 1000).round() / 1000.0;
    final clamped = next.clamp(-5.0, 5.0);
    _setAudioDelaySec(clamped);
    final ms = (clamped * 1000).round();
    _showTransient(
      FiraTransientFeedback(
        icon: Icons.graphic_eq_rounded,
        label: 'Audio ${ms >= 0 ? '+' : ''}${ms}ms',
        accentColor: FiraPalette.darkFlameGold,
      ),
    );
  }

  void _openUnifiedCinemaDrawerV042(PlayerDrawerTab initialTab) {
    if (MpvAudioDeviceController.isDesktopSupported() && !_isMedia3Active) {
      unawaited(_refreshDesktopAudioDevicesV042());
    }
    _openModalWithOsdHold(
      showPlayerUnifiedDrawer(
        context,
        getPlayer: () => _player,
        playerGenerationListenable: _hdrSurfaces.playerGenerationVN,
        getExtraTracksStream: () => _androidMedia3?.tracksStream,
        getExtraActiveTrackStream: () => _androidMedia3?.activeTrackStream,
        initialTab: initialTab,
        getSpeed: () => _speed,
        speedSteps: _VideoPlayerPageState._speedSteps,
        getAbRepeat: () => _abRepeat,
        sleepTimer: _sleepTimer,
        getSeriesSkip: () => _seriesSkipPref,
        onMarkIntroHere: _hasOpticalDiscSupport ? null : _markCurrentAsIntro,
        onMarkOutroHere: _hasOpticalDiscSupport ? null : _markRemainingAsOutro,
        getVideoZoom: () => _videoZoom,
        getVideoFit: () => _videoFit,
        getShaderPreset: () => _shaderPreset,
        getShaderOnlySub4k: () => _shaderOnlySub4k,
        getVideoEq: () => _videoEq,
        getTracks: () => _tracks,
        getActiveTrack: () => _activeTrack,
        externalSubtitles: _mergedExternalSubtitles,
        getExternalSubtitles: () => _mergedExternalSubtitles,
        getAudioDelaySec: () => _audioDelaySec,
        getSubDelaySec: () => _subDelaySec,
        getAudioEnhance: () => _audioEnhance,
        getSecondarySubId: () => _secondarySubId,
        onSecondarySubChanged: _onSecondarySubChanged,
        getSecondarySubPos: () => _secondarySubPos,
        getSecondarySubDelaySec: () => _secondarySubDelaySec,
        onSecondarySubPosChanged: _onSecondarySubPosChanged,
        onSecondarySubDelayChanged: _onSecondarySubDelayChanged,
        getSecondarySubAssOverride: () => _v042.secondarySubAssOverride,
        onSecondarySubAssOverrideChanged: (m) =>
            unawaited(_setSecondarySubAssOverrideV042(m)),
        onSwitchToLibmpv: _isMedia3Active ? _switchMedia3ToLibmpvV042 : null,
        onPreviousSubtitleLine: () =>
            unawaited(_seekRelativeSubtitleLineV042(-1)),
        onRepeatSubtitleLine: () => unawaited(_seekRelativeSubtitleLineV042(0)),
        onNextSubtitleLine: () => unawaited(_seekRelativeSubtitleLineV042(1)),
        getSubtitleEncoding: () => _v042.subtitleEncoding,
        onSubtitleEncodingChanged: (enc) =>
            unawaited(_setSubtitleEncodingV042(enc)),
        getAudioOutputDevices: () => _v042.audioOutputDevices,
        getActiveAudioOutputDevice: () => _v042.activeAudioOutputDevice,
        onSelectAudioOutputDevice:
            MpvAudioDeviceController.isDesktopSupported() && !_isMedia3Active
                ? _selectDesktopAudioDeviceV042
                : null,
        onRefreshAudioOutputDevices:
            MpvAudioDeviceController.isDesktopSupported() && !_isMedia3Active
                ? _refreshDesktopAudioDevicesV042
                : null,
        onVideoEqChanged: _applyVideoEqAndPersistV042,
        getSharpen: () => _v042.sharpen,
        onSharpenChanged: _applyVideoSharpenV042,
        getCropPreset: () => _v042.cropPreset,
        onCropPresetChanged: _applyVideoCropV042,
        getVideoTransform: () => _videoTransform,
        onVideoTransformChanged: _applyVideoTransformV042,
        getVideoPan: () => _v042.videoPan,
        onResetPan: _resetVideoPanV042,
        getDeinterlaceMode: () => _v042.deinterlaceMode,
        onDeinterlaceModeChanged: _applyDeinterlaceV042,
        getMedia3DspNotice: () => _v042.media3DspNotice,
        getBookmarkCount: () => _v042.bookmarks.length,
        onOpenBookmarks: _openBookmarksSheetV042,
        getEditions: () => _v042.editions,
        onSelectEdition: (id) => unawaited(_selectMpvEditionV042(id)),
        getIsRecording: () => _v042.streamRecorder.isRecording,
        onToggleRecording: _toggleStreamRecordingV042,
        getIsMedia3Active: () => _isMedia3Active,
        getIsNativeHdrMpvActive: () =>
            _isAndroidMpvHdrActive || _isPcNativeHdrActive,
        getIsPcNativeHdrActive: () => _isPcNativeHdrActive,
        getIsAdrenoPcHdrActive: () => _isPcNativeHdrAdreno,
        wrapNestedModal: _trackModalForWindowsHdr,
        getDeletableSubtitleUris: () => _deletableDownloadedSubtitleUris,
        onDeleteDownloadedSubtitle: _deleteDownloadedSubtitle,
        onBrowseRemoteSubtitles: _openRemoteSubtitleBrowser,
        qualityLabel: _qualityPreset == PlayerQualityPreset.original
            ? null
            : _qualityPreset.shortLabel,
        hasRouteSwitcher:
            widget.routes.isNotEmpty && widget.onResolveRouteEpisode != null,
        hasChapters: _chapters.isNotEmpty,
        hasQueue: _queue != null && _queue!.items.isNotEmpty,
        onSelectSpeed: (s) => _setPlaybackSpeed(s, showFeedback: false),
        onSetPointA: _setAbPointAV042,
        onSetPointB: _setAbPointBV042,
        onClearAb: _clearAbLoopV042,
        onSeriesSkipChanged: _onSeriesSkipPrefChanged,
        onVideoZoomChanged: _onPinchZoomChanged,
        onVideoFitChanged: (fit) {
          _update(() => _videoFit = fit);
          _backendSyncBoxFit(fit);
          _persistEngineSettings((s) => s.copyWith(defaultVideoFit: fit));
        },
        onShaderPresetChanged: (preset) {
          _customShaderPath = null;
          if (ref.read(customShaderChainProvider).isActive) {
            unawaited(ref.read(customShaderChainProvider.notifier).clearChain());
          }
          _update(() => _shaderPreset = preset);
          _persistEngineSettings((s) => s.copyWith(shaderPreset: preset));
          unawaited(_applyShaderPreset());
        },
        onShaderOnlySub4kChanged: (v) {
          _update(() => _shaderOnlySub4k = v);
          _persistEngineSettings((s) => s.copyWith(shaderOnlySub4k: v));
          if (_hasActiveCustomShaderChainV042) {
            unawaited(
              ref.read(customShaderChainProvider.notifier).setOnlySub4k(v),
            );
          }
          unawaited(_applyShaderPreset(customPath: _customShaderPath));
        },
        onSelectAudioTrack: (t) {
          final gen = _sessionController.generation;
          unawaited(
            _selectAudioTrack(t).then((res) {
              if (!res.isSelected || !_sessionController.isCurrentGeneration(gen)) {
                return;
              }
              unawaited(
                Future<void>.delayed(
                  const Duration(milliseconds: 250),
                  () => _refreshStartupFormatBadges(sessionGen: gen),
                ),
              );
            }),
          );
        },
        onAudioDelayChanged: _setAudioDelaySec,
        onAudioEnhanceChanged: (next) {
          _update(() {
            _audioEnhance = next;
            _volume = next.clampedGain;
            _volumeVN.value = _volume;
          });
          _persistEngineSettings(
            (s) => s.copyWith(
              audioGainPercent: next.clampedGain,
              audioNightModeDrc: next.nightModeDrc,
              audioVoiceBoost: next.voiceBoost,
            ),
          );
          if (_isMedia3Active) {
            unawaited(_backendSetVolume(_volume));
          } else {
            final engine = ref.read(playerEngineSettingsProvider);
            unawaited(
              MpvEngineConfigurator.applyAudioOutput(
                _player,
                passthroughMode: engine.effectiveAudioPassthroughMode,
                channelMode: engine.audioChannelMode,
                enhance: next,
                loudnorm: engine.audioLoudnorm,
                audioPitchCorrection: engine.audioPitchCorrection,
                audioEq: engine.audioEq,
              ),
            );
          }
        },
        onSelectSubtitleTrack: _selectSubtitleTrack,
        onSubDelayChanged: _setSubDelaySec,
        onEngineApplied: () {
          if (_shaderPreset != FiraShaderPreset.off ||
              _hasActiveCustomShaderChainV042 ||
              (_customShaderPath?.isNotEmpty ?? false)) {
            unawaited(_applyShaderPreset(customPath: _customShaderPath));
          }
          unawaited(_refreshLiveTelemetryOnce());
          _onEngineSettingsSyncedInPlayer();
        },
        onOpenQuality: _openQualitySheet,
        onOpenRoutes:
            widget.routes.isNotEmpty && widget.onResolveRouteEpisode != null
                ? _openRoutesSheet
                : null,
        onOpenChapters: _chapters.isNotEmpty ? _openChaptersSheet : null,
        onOpenQueue:
            (_queue?.items.isNotEmpty ?? false) ? _openQueueDrawer : null,
        onOpenAdvancedEngine: _openEngineSettingsSheet,
        onOpenShaderStudio: _openShaderStudioSheetV042,
        onSearchOnlineSubtitles: _openOnlineSubtitleSheet,
        onAiTranslateBilingual: () =>
            unawaited(_openAiBilingualTranslateDialog()),
        onOpenSubtitleStyleSheet: _openSubtitleStyleSheet,
      ),
      isCinemaDrawer: true,
    );
  }
}
