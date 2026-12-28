// Playback resilience wiring for VideoPlayerPage:
// - DirectLinkExpiryRefreshGuard (1-shot silent HTTP 401/403/410 link refresh)
// - StreamStallDowngradeGuard (sliding-window stall detector + quality prompt)
// - PGS decoder capability probe & bitmap/text subtitle render enforcement
// - Cross-platform DoVi P5 remediation result & delayed gpu-next verification

part of 'video_player_page.dart';

extension _VideoPlayerResilience on _VideoPlayerPageState {
  String get _resilienceMediaKey =>
      widget.target.itemUid.isNotEmpty ? widget.target.itemUid : widget.target.uri;

  void _resetPlaybackRecoveryState({bool resetDirectLinkBudget = false}) {
    _errorSelfHeal.reset();
    _playbackErrorVN.value = null;
    _playbackEndedVN.value = false;
    _v042.stallCheckTimer?.cancel();
    _v042.stallCheckTimer = null;
    _v042.stallDowngradeGuard.notifySeek();
    if (resetDirectLinkBudget) {
      _v042.directLinkRefreshGuard.reset(_resilienceMediaKey);
    }
  }

  void _handleMpvStreamError(String rawError) {
    if (_teardown.isDisposed || _isMedia3Active) return;
    final msg = rawError.trim();
    if (msg.isEmpty) return;
    unawaited(AppDiagnosticLog.instance.error('Player', 'libmpv error: $msg'));
    final fallbackUri = widget.opticalDisc?.fallbackPlayableUri;
    if (_discMenuInteractive &&
        !_discFallbackAttempted &&
        fallbackUri != null &&
        fallbackUri.isNotEmpty &&
        (_videoWidth ?? 0) <= 0) {
      _discFallbackAttempted = true;
      unawaited(_fallbackFromNativeDiscMenu(fallbackUri));
      return;
    }
    if (DirectLinkExpiryRefreshGuard.isExpiryError(errorMessage: msg) &&
        !_v042.directLinkRefreshGuard.isExhausted(_resilienceMediaKey)) {
      unawaited(_trySilentDirectLinkExpiryRefresh(msg));
      return;
    }
    _surfaceMpvError(msg);
  }

  void _surfaceMpvError(String msg) {
    if (_teardown.isDisposed || _isMedia3Active) return;
    final nextErr = _errorSelfHeal.onError(
      msg,
      activelyRendering:
          _playing &&
          _positionVN.value > const Duration(milliseconds: 500) &&
          (_videoWidth ?? 0) > 0,
    );
    if (nextErr != null) {
      _playbackErrorVN.value = nextErr;
    }
  }

  Future<String?> _resolveFreshDirectStreamUrl() async {
    if (_teardown.isDisposed || !mounted) return null;
    if (widget.target.itemId > 0) {
      final resolved = await _core.resolvePlayback(widget.target.itemId);
      final uri = resolved?.uri.trim();
      if (uri != null && uri.isNotEmpty) return uri;
    }
    if (widget.onResolveRouteEpisode != null) {
      final resolved = await widget.onResolveRouteEpisode!(
        widget.initialRouteIndex,
        _queue?.currentIndex ?? 0,
      );
      final uri = resolved?.$1.uri.trim();
      if (uri != null && uri.isNotEmpty) return uri;
    }
    if (widget.onResolveQueueEpisode != null && _queue != null) {
      final resolved = await widget.onResolveQueueEpisode!(_queue!.currentIndex);
      final uri = resolved?.$1.uri.trim();
      if (uri != null && uri.isNotEmpty) return uri;
    }
    if (_playbackStreamInfo?.transcodable == true) {
      final info = await renegotiatePlaybackQuality(
        core: _core,
        uri: _activeStreamUri,
        preset: _qualityPreset,
      );
      final uri = info?.uri.trim();
      if (uri != null && uri.isNotEmpty) return uri;
    }
    return null;
  }

  Future<void> _trySilentDirectLinkExpiryRefresh(String errorMsg) async {
    final res = await _v042.directLinkRefreshGuard.tryRefresh(
      mediaKey: _resilienceMediaKey,
      errorMessage: errorMsg,
      refreshLink: _resolveFreshDirectStreamUrl,
    );
    if (_teardown.isDisposed || !mounted) return;
    if (res.status == DirectLinkRefreshStatus.inFlight) return;
    if (!res.didRefresh) {
      _surfaceMpvError(errorMsg);
      return;
    }

    final refreshedUrl = res.refreshedUrl!;
    unawaited(
      AppDiagnosticLog.instance.info(
        'Player',
        'Expired direct link refreshed (HTTP ${res.statusCode ?? '?'}); reopening stream',
      ),
    );
    _activeStreamUri = refreshedUrl;
    _resetPlaybackRecoveryState();
    final settings = await PlayerEngineSettings.resolveWithDiskCacheSettings(
      _core,
      ref.read(playerEngineSettingsProvider),
    );
    if (_teardown.isDisposed || !mounted) return;
    final reopened = await _reopenActiveStreamForQuality(
      uri: refreshedUrl,
      startPosition: _positionVN.value,
      autoPlay: true,
      engineSettings: settings,
    );
    if (!reopened && mounted && !_teardown.isDisposed) {
      _surfaceMpvError(errorMsg);
      return;
    }
    if (mounted && !_teardown.isDisposed) {
      final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.refresh_rounded,
          label: zh ? '直链已自动刷新' : 'Stream link refreshed',
          accentColor: FiraPalette.darkCinemaCyan,
        ),
      );
    }
  }

  int? _currentEstimatedBitrateKbps() {
    final presetKbps = _qualityPreset.maxBitrateKbps;
    if (presetKbps != null && presetKbps > 0) return presetKbps;
    final infoBps =
        _playbackStreamInfo?.actualBitrateBps ??
        _playbackStreamInfo?.sourceBitrateBps;
    if (infoBps != null && infoBps > 0) return (infoBps / 1000).round();
    final liveBps = _telemetryVN.value.videoBitrateBps;
    if (liveBps != null && liveBps > 0) return (liveBps / 1000).round();
    return _playbackStreamInfo?.transcodable == true ? 20000 : null;
  }

  void _onResilienceBufferingChanged(
    bool buffering, {
    required bool isMedia3,
  }) {
    if (_teardown.isDisposed) return;
    _bufferingVN.value = buffering;
    if (!isMedia3) {
      _errorSelfHeal.notifyBufferingChanged(buffering);
    }
    final bitrateKbps = _currentEstimatedBitrateKbps();
    final decision = _v042.stallDowngradeGuard.onBufferingChanged(
      buffering: buffering,
      isPlaying: _playing || _desiredPlaying,
      currentBitrateKbps: bitrateKbps,
    );
    _v042.stallCheckTimer?.cancel();
    _v042.stallCheckTimer = null;
    if (buffering && (_playing || _desiredPlaying)) {
      _v042.stallCheckTimer = Timer(
        _v042.stallDowngradeGuard.minStallDuration +
            const Duration(milliseconds: 150),
        () {
          if (_teardown.isDisposed || !mounted || !_bufferingVN.value) return;
          final active = _v042.stallDowngradeGuard.checkActiveStall(
            currentBitrateKbps: _currentEstimatedBitrateKbps(),
          );
          if (active.shouldDowngrade) {
            _presentStallDowngradeSuggestion(active);
          }
        },
      );
    }
    if (decision.shouldDowngrade) {
      _presentStallDowngradeSuggestion(decision);
    }
  }

  void _presentStallDowngradeSuggestion(StallDowngradeDecision decision) {
    if (_teardown.isDisposed || !mounted || _switchingQuality) return;
    if (_playbackStreamInfo?.transcodable != true) return;
    final nextPreset = suggestLowerQualityPreset(
      _qualityPreset,
      suggestedBitrateKbps: decision.suggestedBitrateKbps,
    );
    if (nextPreset == null) return;
    _v042.stallDowngradeGuard.markDowngradeHandled();

    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final prompt = zh
        ? '网络连续卡顿，建议切换至 ${nextPreset.shortLabel}'
        : 'Repeated buffering — switch to ${nextPreset.shortLabel}?';
    final actionLabel = zh ? '切换画质' : 'Switch';
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(prompt),
          action: SnackBarAction(
            label: actionLabel,
            onPressed: () {
              if (mounted && !_teardown.isDisposed) {
                unawaited(_applyQualityPreset(nextPreset));
              }
            },
          ),
        ),
      );
    } else {
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.network_check_rounded,
          label: prompt,
          accentColor: FiraPalette.darkFlameGold,
        ),
        duration: const Duration(seconds: 3),
      );
    }
  }

  Future<void> _probePgsDecoderSupportOnce() async {
    if (_teardown.isDisposed || _isMedia3Active) return;
    if (_v042.pgsDecoderSupported != null) return;
    _v042.pgsDecoderSupported =
        await MpvEngineConfigurator.probePgsDecoderSupport(_player);
  }

  Future<FiraSubtitleRenderDecision> _evaluateSubtitleRenderDecision(
    SubtitleTrack track,
  ) async {
    final isPgs = isPgsSubtitleTrack(
      codec: track.codec,
      filePathOrUri: track.uri ? track.id : null,
      title: track.title,
    );
    if (isPgs && _v042.pgsDecoderSupported == null && !_isMedia3Active) {
      _v042.pgsDecoderSupported =
          await MpvEngineConfigurator.probePgsDecoderSupport(_player);
    }
    final decision = resolveSubtitleRenderDecision(
      hasSelectedSubtitle: track.id != 'no',
      codec: track.codec,
      filePathOrUri: track.uri ? track.id : null,
      isPgsOverride: isPgs,
      pgsDecoderAvailable: _v042.pgsDecoderSupported,
      preferFlutterTextOverlay: false,
    );
    if (decision.pgsUnsupportedWarning && mounted && !_teardown.isDisposed) {
      unawaited(
        AppDiagnosticLog.instance.warn(
          'Subtitle',
          'Selected PGS bitmap subtitle (${track.title ?? track.id}), but active libmpv build lacks pgssub decoder',
        ),
      );
      final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
      final msg = zh
          ? '当前 libmpv 内核不支持 PGS 蓝光图形字幕，请选择 SRT/ASS 字幕'
          : 'PGS bitmap subtitles are not supported by this libmpv build; choose an SRT/ASS track';
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.subtitles_off_rounded,
          label: zh ? '不支持 PGS 图形字幕' : 'PGS subtitles unsupported',
          accentColor: FiraPalette.darkFlameGold,
        ),
        duration: const Duration(seconds: 3),
      );
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(msg)),
      );
    }
    return decision;
  }

  void _handleDoviP5FixOutcome(
    DoviP5FixResult result, {
    required PlayerEngineSettings settings,
  }) {
    if (_teardown.isDisposed || !mounted) return;
    switch (result) {
      case DoviP5FixResult.none:
        return;
      case DoviP5FixResult.cleanedUp:
        _androidDv5FixApplied = false;
        unawaited(
          AppDiagnosticLog.instance.info(
            'Player',
            'Removed stale Dolby Vision Profile 5 portable GLSL shader',
          ),
        );
        return;
      case DoviP5FixResult.libplaceboGpuNext:
        final firstTime = !_androidDv5FixApplied;
        _androidDv5FixApplied = true;
        _hwdecWatcher.setSuppressed(true);
        unawaited(
          AppDiagnosticLog.instance.info(
            'Player',
            'Dolby Vision Profile 5 (IPTPQc2) detected: switched to vo=gpu-next + multi-threaded SW HEVC decode for libplacebo RPU color reshaping',
          ),
        );
        if (firstTime) {
          _showTransient(
            const FiraTransientFeedback(
              icon: Icons.hd_rounded,
              label: 'Dolby Vision P5 · libplacebo',
              accentColor: FiraPalette.darkFlameGold,
            ),
          );
        }
        if (!_v042.doviGpuNextFallbackVerified &&
            settings.enableDoviP5ShaderFallback) {
          _v042.doviGpuNextFallbackVerified = true;
          _v042.doviGpuNextVerifyTimer?.cancel();
          _v042.doviGpuNextVerifyTimer = Timer(
            const Duration(milliseconds: 700),
            () => unawaited(_verifyDoviGpuNextOrAttachPortableShader()),
          );
        }
        unawaited(
          Future<void>.delayed(
            const Duration(milliseconds: 450),
            _refreshStartupFormatBadges,
          ),
        );
        return;
      case DoviP5FixResult.portableGlslShader:
        final firstTime = !_androidDv5FixApplied;
        _androidDv5FixApplied = true;
        if (!kIsWeb && Platform.isAndroid) {
          _hwdecWatcher.setSuppressed(true);
        }
        unawaited(
          AppDiagnosticLog.instance.info(
            'Player',
            'Dolby Vision Profile 5 (IPTPQc2) detected: attached portable IPT-PQ-c2 GLSL fallback shader on vo=gpu',
          ),
        );
        if (firstTime) {
          _showTransient(
            const FiraTransientFeedback(
              icon: Icons.hd_rounded,
              label: 'Dolby Vision P5 · GLSL Shader',
              accentColor: FiraPalette.darkFlameGold,
            ),
          );
        }
        unawaited(
          Future<void>.delayed(
            const Duration(milliseconds: 450),
            _refreshStartupFormatBadges,
          ),
        );
        return;
    }
  }

  Future<void> _verifyDoviGpuNextOrAttachPortableShader() async {
    if (_teardown.isDisposed || !mounted || _isMedia3Active || _switchingKernel) {
      return;
    }
    final settings = ref.read(playerEngineSettingsProvider);
    if (!settings.enableDoviP5ShaderFallback) return;
    final attached = await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
      _player,
      settings: settings,
    );
    if (attached && mounted && !_teardown.isDisposed) {
      unawaited(
        AppDiagnosticLog.instance.info(
          'Player',
          'vo=gpu-next unavailable after VO reinit: attached portable DoVi P5 GLSL fallback shader on vo=gpu',
        ),
      );
      _showTransient(
        const FiraTransientFeedback(
          icon: Icons.hd_rounded,
          label: 'Dolby Vision P5 · GLSL Shader',
          accentColor: FiraPalette.darkFlameGold,
        ),
      );
    }
  }
}
