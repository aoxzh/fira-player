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
    _recoveryController.reset(
      mediaKey: _resilienceMediaKey,
      resetDirectLinkBudget: resetDirectLinkBudget,
    );
    _playbackErrorVN.value = null;
    _playbackEndedVN.value = false;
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
    if (_recoveryController.canAttemptDirectLinkRefresh(
      mediaKey: _resilienceMediaKey,
      errorMessage: msg,
    )) {
      unawaited(_trySilentDirectLinkExpiryRefresh(msg));
      return;
    }
    _surfaceMpvError(msg);
  }

  void _surfaceMpvError(String msg) {
    if (_teardown.isDisposed || _isMedia3Active) return;
    final nextErr = _recoveryController.evaluateMpvError(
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

  List<FiraExternalSubtitle> _mergeRefreshedExternalSubtitles(
    List<FiraExternalSubtitle>? refreshed,
  ) {
    final base = _mergedExternalSubtitles;
    if (refreshed == null || refreshed.isEmpty) return base;
    final seen = <String>{
      for (final s in base)
        if (s.uri.trim().isNotEmpty) s.uri.trim().toLowerCase(),
    };
    final out = <FiraExternalSubtitle>[...base];
    for (final s in refreshed) {
      final k = s.uri.trim().toLowerCase();
      if (k.isNotEmpty && seen.add(k)) out.add(s);
    }
    return out;
  }

  Future<
    ({
      String uri,
      bool hasExplicitHeaders,
      Map<String, String>? httpHeaders,
      List<FiraExternalSubtitle>? externalSubtitles,
      PlaybackDeliveryContext? deliveryContext,
    })?
  >
  _resolveFreshDirectStreamUrl() async {
    if (_teardown.isDisposed || !mounted) return null;
    if (widget.target.itemId > 0) {
      FiraPlaybackTarget? resolved;
      if (widget.target.fileId != null) {
        resolved = await _core.resolvePlaybackForFile(
          widget.target.itemId,
          widget.target.fileId!,
          profileId: widget.target.profileId,
        );
      }
      final fileUri = resolved?.uri.trim();
      if (fileUri == null || fileUri.isEmpty) {
        resolved = await _core.resolvePlayback(
          widget.target.itemId,
          profileId: widget.target.profileId,
        );
      }
      final uri = resolved?.uri.trim();
      if (uri != null && uri.isNotEmpty) {
        return (
          uri: uri,
          hasExplicitHeaders: false,
          httpHeaders: null,
          externalSubtitles: resolved?.externalSubtitles,
          deliveryContext: resolved?.deliveryContext,
        );
      }
    }
    final directRef = _directMediaRef;
    if (directRef != null) {
      try {
        final session = await _core.directResolvePlayback(
          directRef.sourceId,
          directRef.remoteId,
        );
        final uri = session.uri.trim();
        if (uri.isNotEmpty) {
          return (
            uri: uri,
            hasExplicitHeaders: false,
            httpHeaders: null,
            externalSubtitles: session.externalSubtitles,
            deliveryContext: session.toDeliveryContext(),
          );
        }
      } catch (_) {}
    }
    if (widget.onResolveRouteEpisode != null) {
      final resolved = await widget.onResolveRouteEpisode!(
        widget.initialRouteIndex,
        _queue?.currentIndex ?? 0,
      );
      final uri = resolved?.$1.uri.trim();
      if (uri != null && uri.isNotEmpty) {
        return (
          uri: uri,
          hasExplicitHeaders: true,
          httpHeaders: resolved?.$2,
          externalSubtitles: resolved?.$1.externalSubtitles,
          deliveryContext: resolved?.$1.deliveryContext,
        );
      }
    }
    if (widget.onResolveQueueEpisode != null && _queue != null) {
      final resolved = await widget.onResolveQueueEpisode!(_queue!.currentIndex);
      final uri = resolved?.$1.uri.trim();
      if (uri != null && uri.isNotEmpty) {
        return (
          uri: uri,
          hasExplicitHeaders: true,
          httpHeaders: resolved?.$2,
          externalSubtitles: resolved?.$1.externalSubtitles,
          deliveryContext: resolved?.$1.deliveryContext,
        );
      }
    }
    if (_playbackStreamInfo?.transcodable == true) {
      final info = await renegotiatePlaybackQuality(
        core: _core,
        uri: _activeStreamUri,
        preset: _qualityPreset,
        deliveryContext: _sessionController.session.deliveryContext,
      );
      final uri = info?.uri.trim();
      if (uri != null && uri.isNotEmpty) {
        return (
          uri: uri,
          hasExplicitHeaders: false,
          httpHeaders: null,
          externalSubtitles: null,
          deliveryContext: info?.toDeliveryContext(
            viaProxy: _sessionController.session.deliveryContext.viaProxy,
            proxyCredentialToken:
                _sessionController.session.deliveryContext.proxyCredentialToken,
          ),
        );
      }
    }
    return null;
  }

  Future<void> _trySilentDirectLinkExpiryRefresh(String errorMsg) async {
    final gen = _sessionController.beginDirectLinkRefresh();
    try {
      ({
        String uri,
        bool hasExplicitHeaders,
        Map<String, String>? httpHeaders,
        List<FiraExternalSubtitle>? externalSubtitles,
        PlaybackDeliveryContext? deliveryContext,
      })? refreshedTarget;
      final guarded = await _recoveryController.tryRefreshDirectLink(
        sessionGeneration: gen,
        mediaKey: _resilienceMediaKey,
        errorMessage: errorMsg,
        refreshLink: () async {
          final resolved = await _resolveFreshDirectStreamUrl();
          refreshedTarget = resolved;
          return resolved?.uri;
        },
      );
      if (guarded.stale || _teardown.isDisposed || !mounted) return;
      if (guarded.inFlight) return;
      final res = guarded.result;
      if (res == null || !guarded.didRefresh) {
        _surfaceMpvError(errorMsg);
        return;
      }

      final refreshedUrl = res.refreshedUrl!;
      final hasExplicitHeaders = refreshedTarget?.hasExplicitHeaders ?? false;
      final refreshedHeaders = hasExplicitHeaders
          ? refreshedTarget?.httpHeaders
          : _activeHttpHeaders;
      final refreshedExternalSubtitles = _mergeRefreshedExternalSubtitles(
        refreshedTarget?.externalSubtitles,
      );
      unawaited(
        AppDiagnosticLog.instance.info(
          'Player',
          'Expired direct link refreshed (HTTP ${res.statusCode ?? '?'}); reopening stream',
        ),
      );
      final settings = await PlayerEngineSettings.resolveWithDiskCacheSettings(
        _core,
        ref.read(playerEngineSettingsProvider),
      );
      if (_teardown.isDisposed ||
          !mounted ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      final reopened = await _reopenActiveStreamForQuality(
        uri: refreshedUrl,
        startPosition: _positionVN.value,
        autoPlay: _desiredPlaying,
        engineSettings: settings,
        sessionGen: gen,
        httpHeaders: refreshedHeaders,
        overrideHttpHeaders: hasExplicitHeaders,
        externalSubtitles: refreshedExternalSubtitles,
        deliveryContext: refreshedTarget?.deliveryContext,
      );
      if (!reopened || !_sessionController.isCurrentGeneration(gen)) {
        if (mounted &&
            !_teardown.isDisposed &&
            _sessionController.isCurrentGeneration(gen)) {
          _surfaceMpvError(errorMsg);
        }
        return;
      }
      _sessionController.commitDirectLinkRefresh(
        gen,
        refreshedUri: refreshedUrl,
        httpHeaders: refreshedHeaders,
        overrideHttpHeaders: hasExplicitHeaders,
        deliveryContext: refreshedTarget?.deliveryContext,
      );
      final extraSubs = refreshedTarget?.externalSubtitles;
      if (extraSubs != null && extraSubs.isNotEmpty) {
        final seen = <String>{
          for (final s in _sidecarSubs)
            if (s.uri.trim().isNotEmpty) s.uri.trim().toLowerCase(),
        };
        _sidecarSubs = [
          ..._sidecarSubs,
          for (final s in extraSubs)
            if (s.uri.trim().isNotEmpty && seen.add(s.uri.trim().toLowerCase())) s,
        ];
      }
      final prevThumb = _liveThumbController;
      final platform = _player.platform;
      _liveThumbController = LiveThumbnailPreviewController(
        uri: refreshedUrl,
        httpHeaders: _activeHttpHeaders,
        libmpvPath: platform is NativePlayer ? platform.nativeLibraryPath : null,
      );
      unawaited(prevThumb.dispose());
      _resetPlaybackRecoveryState();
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
    } finally {
      _sessionController.finishDirectLinkRefresh(gen);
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
    final gen = _sessionController.generation;
    final decision = _recoveryController.onBufferingChanged(
      sessionGeneration: gen,
      buffering: buffering,
      isMedia3: isMedia3,
      isPlayingOrDesired: _playing || _desiredPlaying,
      estimateBitrateKbps: _currentEstimatedBitrateKbps,
      isStillBuffering: () =>
          !_teardown.isDisposed && mounted && _bufferingVN.value,
      onDelayedDowngrade: _presentStallDowngradeSuggestion,
    );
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
    _recoveryController.markDowngradeHandled();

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
    DoviP5FixOutcome outcome, {
    required PlayerEngineSettings settings,
  }) {
    if (_teardown.isDisposed || !mounted) return;
    final tier = outcome.mitigationTier;
    final statusLabel = outcome.tierStatusLabel;
    final isVerifiedOutput = outcome.hasVerifiedDoviP5Output;
    final isExperimentalTier =
        tier.isExperimental || outcome.isExperimentalFallback;

    switch (outcome.result) {
      case DoviP5FixResult.none:
        if (outcome.resolvedProfile == 5) {
          _recordDoviP5FixOutcome(outcome);
          final badgeGen = _sessionController.generation;
          unawaited(
            Future<void>.delayed(
              const Duration(milliseconds: 250),
              () => _refreshStartupFormatBadges(sessionGen: badgeGen),
            ),
          );
        }
        if (!_androidDv5FixApplied &&
            settings.hwdecMode != FiraHwdecMode.software) {
          _hwdecWatcher.setSuppressed(false);
        }
        return;
      case DoviP5FixResult.cleanedUp:
        _androidDv5FixApplied = false;
        _recordDoviP5FixOutcome(null);
        if (settings.hwdecMode != FiraHwdecMode.software) {
          _hwdecWatcher.setSuppressed(false);
        }
        unawaited(
          AppDiagnosticLog.instance.info(
            'Player',
            outcome.diagnosticLogMessage,
          ),
        );
        return;
      case DoviP5FixResult.libplaceboGpuNext:
        final firstTime = !_androidDv5FixApplied;
        _androidDv5FixApplied = true;
        _hwdecWatcher.setSuppressed(true);
        _recordDoviP5FixOutcome(outcome);
        unawaited(
          AppDiagnosticLog.instance.info(
            'Player',
            'DoVi P5 gpu-next applied: tier=${tier.diagnosticTag}, '
                'verifiedOutput=$isVerifiedOutput, status="$statusLabel" '
                '(${outcome.diagnosticLogMessage})',
          ),
        );
        if (firstTime) {
          _showTransient(
            FiraTransientFeedback(
              icon: isVerifiedOutput
                  ? Icons.verified_rounded
                  : (isExperimentalTier
                        ? Icons.science_outlined
                        : Icons.hd_rounded),
              label: statusLabel,
              accentColor: isVerifiedOutput
                  ? FiraPalette.darkFlameGold
                  : FiraPalette.darkCinemaCyan,
            ),
          );
        }
        if (!_v042.doviGpuNextFallbackVerified &&
            settings.enableDoviP5ShaderFallback) {
          _v042.doviGpuNextFallbackVerified = true;
          final gen = _sessionController.generation;
          _v042.doviGpuNextVerifyTimer?.cancel();
          _v042.doviGpuNextVerifyTimer = Timer(
            const Duration(milliseconds: 700),
            () => unawaited(_verifyDoviGpuNextOrAttachPortableShader(sessionGen: gen)),
          );
        }
        final badgeGen = _sessionController.generation;
        unawaited(
          Future<void>.delayed(
            const Duration(milliseconds: 450),
            () => _refreshStartupFormatBadges(sessionGen: badgeGen),
          ),
        );
        return;
      case DoviP5FixResult.portableGlslShader:
        final firstTime = !_androidDv5FixApplied;
        _androidDv5FixApplied = true;
        _recordDoviP5FixOutcome(outcome);
        if (!kIsWeb && Platform.isAndroid) {
          _hwdecWatcher.setSuppressed(true);
        } else if (settings.hwdecMode != FiraHwdecMode.software) {
          _hwdecWatcher.setSuppressed(false);
        }
        unawaited(
          AppDiagnosticLog.instance.info(
            'Player',
            'DoVi P5 static shader attached: tier=${tier.diagnosticTag}, '
                'verifiedOutput=$isVerifiedOutput, status="$statusLabel" '
                '(${outcome.diagnosticLogMessage})',
          ),
        );
        if (firstTime) {
          _showTransient(
            FiraTransientFeedback(
              icon: Icons.science_outlined,
              label: statusLabel,
              accentColor: FiraPalette.darkCinemaCyan,
            ),
          );
        }
        final badgeGen = _sessionController.generation;
        unawaited(
          Future<void>.delayed(
            const Duration(milliseconds: 450),
            () => _refreshStartupFormatBadges(sessionGen: badgeGen),
          ),
        );
        return;
    }
  }

  Future<void> _verifyDoviGpuNextOrAttachPortableShader({int? sessionGen}) async {
    final gen = sessionGen ?? _sessionController.generation;
    if (_teardown.isDisposed ||
        !mounted ||
        _isMedia3Active ||
        _switchingKernel ||
        !_sessionController.isCurrentGeneration(gen)) {
      return;
    }
    final settings = ref.read(playerEngineSettingsProvider);
    if (!settings.enableDoviP5ShaderFallback) return;
    final attached = await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
      _player,
      settings: settings,
    );
    if (attached &&
        mounted &&
        !_teardown.isDisposed &&
        _sessionController.isCurrentGeneration(gen)) {
      final fallbackOutcome = DoviP5FixOutcome(
        result: DoviP5FixResult.portableGlslShader,
        buildCapability: _effectiveDoviBuildCapability,
        resolvedProfile: 5,
        mitigationTier: DoviP5MitigationTier.experimentalStaticIptPqShader,
        verificationLevel:
            _effectiveDoviBuildCapability?.verificationLevel ??
            MpvDoviVerificationLevel.unverified,
        voCurrent: 'gpu',
        isAndroid: !kIsWeb && Platform.isAndroid,
        diagnosticNote:
            'vo=gpu-next unavailable after VO reinit: attached experimental static DoVi P5 GLSL shader on vo=gpu (no frame-level RPU metadata)',
      );
      _recordDoviP5FixOutcome(fallbackOutcome, sessionGen: gen);
      unawaited(
        AppDiagnosticLog.instance.info(
          'Player',
          fallbackOutcome.diagnosticLogMessage,
        ),
      );
      _showTransient(
        FiraTransientFeedback(
          icon: Icons.science_outlined,
          label: fallbackOutcome.tierStatusLabel,
          accentColor: FiraPalette.darkCinemaCyan,
        ),
      );
      unawaited(_refreshStartupFormatBadges(sessionGen: gen));
    }
  }
}
