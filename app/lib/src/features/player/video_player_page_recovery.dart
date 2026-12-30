// SPDX-License-Identifier: MPL-2.0
// Generation-guarded error retry and software-decode reopen helpers delegating
// to [PlaybackSessionController], [ExternalSubtitleRegistry], and [PlaybackTrackController].

part of 'video_player_page.dart';

extension _VideoPlayerRecovery on _VideoPlayerPageState {
  Future<void> _retryPlaybackFromError() async {
    if (_teardown.isDisposed || !mounted) return;
    final gen = _sessionController.beginErrorRecovery(reason: 'retry');
    try {
      _resetTrackRestoreState(clearPostSwitchTracks: true, clearDv5Flags: true);
      _resetPlaybackRecoveryState(resetDirectLinkBudget: true);
      final resumePos = _positionVN.value;
      final handoff = _trackController.captureHandoffIdentities(
        activeTrack: _activeTrack,
        availableTracks: _tracks,
        knownIdentities: _androidMedia3?.trackIdentitiesById,
        activeExternalSubUri:
            _androidMedia3?.externalSubtitleUriForTrack(_activeTrack.subtitle),
      );
      if (_isMedia3Active) {
        final allowInsecureTls =
            await AndroidMedia3Engine.resolveAllowInsecureTls(
              core: _core,
              uri: _activeStreamUri,
              directSourceId: _directMediaRef?.sourceId,
            );
        if (_teardown.isDisposed ||
            !mounted ||
            !_isMedia3Active ||
            !_sessionController.isCurrentGeneration(gen)) {
          return;
        }
        final selectedExtSubUri = _androidMedia3!.externalSubtitleUriForTrack(
          _activeTrack.subtitle,
        );
        await _androidMedia3!.openWithResult(
          uri: _activeStreamUri,
          httpHeaders: _activeHttpHeaders,
          start: resumePos,
          autoPlay: _desiredPlaying,
          externalSubtitles: _mergedExternalSubtitles,
          allowInsecureTls: allowInsecureTls,
          audioPassthroughMode: ref
              .read(playerEngineSettingsProvider)
              .effectiveAudioPassthroughMode,
          initialAudioIndex: _currentAudioIndexForReopen(),
          initialSubtitleIndex: selectedExtSubUri != null
              ? null
              : _currentSubtitleIndexForReopen(),
          initialAudioIdentity: handoff.audioIdentity,
          initialSubtitleIdentity:
              selectedExtSubUri != null ? null : handoff.subtitleIdentity,
          selectedExternalSubUri: selectedExtSubUri,
        );
        if (_sessionController.isCurrentGeneration(gen)) {
          _backendCoordinator.rebindGeneration(gen);
        }
        return;
      }
      final settings = await PlayerEngineSettings.resolveWithDiskCacheSettings(
        _core,
        ref.read(playerEngineSettingsProvider),
      );
      if (_teardown.isDisposed ||
          !mounted ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      _externalSubtitleRegistry.clearForMediaReopen();
      await openPlayerMediaTarget(
        player: _player,
        target: _buildActiveResumeTarget(resumePos),
        engineSettings: settings,
        autoPlay: _desiredPlaying,
        isMounted: () => mounted && _sessionController.isCurrentGeneration(gen),
        isDisposed: () => _teardown.isDisposed,
        teardown: _teardown,
        httpHeaders: _activeHttpHeaders,
        opticalDisc: widget.opticalDisc,
        bluraySettings: ref.read(blurayMenuSettingsProvider),
        subtitleStyle: ref.read(subtitleStyleConfigProvider),
        startFromBeginning: false,
        deferExternalSubtitleMount: true,
        preserveNativeHdrSurfaceProps: _isAndroidMpvHdrActive,
        preservePcNativeHdrSurfaceProps: _isPcNativeHdrActive,
        preserveAdrenoHdrComputePeak: _isPcNativeHdrAdreno,
      );
      if (_sessionController.isCurrentGeneration(gen)) {
        _backendCoordinator.rebindGeneration(gen);
        unawaited(
          _reapplyLibmpvPlaybackStateAfterOpen(
            settings,
            restoreDelaysAndVolume: true,
            sessionGen: gen,
          ),
        );
      }
    } finally {
      _sessionController.finishErrorRecovery(gen);
    }
  }

  Future<void> _switchToSoftwareDecodeAndReopen() async {
    if (_teardown.isDisposed || !mounted) return;
    _resetTrackRestoreState(clearPostSwitchTracks: true, clearDv5Flags: true);
    _resetPlaybackRecoveryState();
    final current = ref.read(playerEngineSettingsProvider);
    final swSettings = current.copyWith(hwdecMode: FiraHwdecMode.software);
    _hwdecWatcher.updateRequestedMode(FiraHwdecMode.software);
    _persistEngineSettings((s) => s.copyWith(hwdecMode: FiraHwdecMode.software));
    if (_isMedia3Active || _isAndroidMpvHdrActive) {
      await _switchPlaybackKernelLive(
        FiraActivePlaybackKernel.libmpvTexture,
        reason: 'SW Decode · libmpv',
      );
      return;
    }
    final gen = _sessionController.beginErrorRecovery(reason: 'sw_decode');
    try {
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
      if (_teardown.isDisposed ||
          !mounted ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      _externalSubtitleRegistry.clearForMediaReopen();
      await openPlayerMediaTarget(
        player: _player,
        target: _buildActiveResumeTarget(_positionVN.value),
        engineSettings: resolved,
        autoPlay: _desiredPlaying,
        isMounted: () => mounted && _sessionController.isCurrentGeneration(gen),
        isDisposed: () => _teardown.isDisposed,
        teardown: _teardown,
        httpHeaders: _activeHttpHeaders,
        opticalDisc: widget.opticalDisc,
        bluraySettings: ref.read(blurayMenuSettingsProvider),
        subtitleStyle: ref.read(subtitleStyleConfigProvider),
        startFromBeginning: false,
        deferExternalSubtitleMount: true,
        preserveNativeHdrSurfaceProps: _isAndroidMpvHdrActive,
        preservePcNativeHdrSurfaceProps: _isPcNativeHdrActive,
        preserveAdrenoHdrComputePeak: _isPcNativeHdrAdreno,
      );
      if (mounted &&
          !_teardown.isDisposed &&
          _sessionController.isCurrentGeneration(gen)) {
        _backendCoordinator.rebindGeneration(gen);
        unawaited(
          _reapplyLibmpvPlaybackStateAfterOpen(
            resolved,
            restoreDelaysAndVolume: true,
            sessionGen: gen,
          ),
        );
        _showTransient(
          const FiraTransientFeedback(
            icon: Icons.memory_rounded,
            label: 'SW Decode (hwdec=no)',
            accentColor: FiraPalette.darkCinemaCyan,
          ),
        );
      }
    } finally {
      _sessionController.finishErrorRecovery(gen);
    }
  }

  Future<void> _attachDiscMenuActiveObserver() async {
    final prev = _unobserveDiscMenuActive;
    if (prev != null) await prev();
    if (_teardown.isDisposed || !mounted) return;
    _unobserveDiscMenuActive = await MpvInteractiveDiscNav.observeDiscMenuActive(
      _player,
      _onDiscMenuActiveChanged,
    );
  }

  void _handlePlayerLogForBluray(PlayerLog log) {
    if (_teardown.isDisposed || !mounted) return;
    final alert = classifyMpvBlurayLog(log.prefix, log.text);
    if (alert == null || _lastBlurayAlert?.kind == alert.kind) return;
    _lastBlurayAlert = alert;
    unawaited(
      AppDiagnosticLog.instance.warn(
        'BlurayMenu',
        '${alert.kind.name}: ${alert.rawMessage}',
      ),
    );
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    _showTransient(FiraTransientFeedback(
      icon: Icons.album_rounded, label: alert.title(zh),
      subtitle: alert.detail(zh), accentColor: FiraPalette.darkFlameGold,
    ));
  }

  Future<void> _fallbackFromNativeDiscMenu(String fallbackUri) async {
    final gen = _sessionController.beginErrorRecovery(reason: 'disc_fallback');
    try {
      if (_teardown.isDisposed || !mounted) return;
      _update(() => _discMenuInteractive = false);
      _playbackErrorVN.value = null;
      _externalSubtitleRegistry.clearForMediaReopen();
      await _player.open(
        Media(fallbackUri, httpHeaders: _activeHttpHeaders),
        play: true,
      );
      if (!mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      final l10n = AppLocalizations.of(context);
      final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
      final reason = _lastBlurayAlert?.title(zh);
      _showTransient(FiraTransientFeedback(
        icon: Icons.album_rounded,
        label: reason ?? l10n.playerDiscFallbackTitle,
        subtitle: _lastBlurayAlert?.detail(zh) ?? l10n.playerDiscFallbackSubtitle,
        accentColor: FiraPalette.darkFlameGold,
      ));
    } catch (_) {
    } finally {
      _sessionController.finishErrorRecovery(gen);
    }
  }

  Future<void> _openOrToggleInteractiveDiscMenu({bool popup = false}) async {
    final disc = widget.opticalDisc;
    final lowerUri = widget.target.uri.toLowerCase();
    final isNativeDisc = lowerUri.startsWith('bd://') || lowerUri.startsWith('dvd://');
    if (disc == null && !isNativeDisc) return;

    if (isNativeDisc || _discMenuInteractive) {
      if (mounted) {
        _osdVisibleVN.value = false;
        _update(() {
          _discMenuInteractive = true;
          _discMenuPinned = true;
        });
      }
      await MpvInteractiveDiscNav.sendCommand(
        _player,
        popup ? BlurayDiscNavCommand.popup : BlurayDiscNavCommand.menu,
      );
      return;
    }
    if (disc != null) {
      final gen = _sessionController.beginOpen(reason: 'disc_menu');
      _discFallbackAttempted = false;
      _lastBlurayAlert = null;
      _videoWidth = null;
      _videoHeight = null;
      _playbackErrorVN.value = null;
      final bdSettings = ref.read(blurayMenuSettingsProvider);
      await BlurayRuntimeManager.instance.syncWithSettings(bdSettings);
      if (_teardown.isDisposed ||
          !mounted ||
          !_sessionController.isCurrentGeneration(gen)) {
        return;
      }
      final menuCfg = disc.copyWith(
        interactiveMenu: true,
        regionCode: bdSettings.regionCode,
        bypassUoRestrictions: bdSettings.bypassUoRestrictions,
        keyFilePath: bdSettings.keyFilePath,
      );
      await MpvInteractiveDiscNav.configureOpticalDiscDevice(_player, menuCfg);
      if (mounted && _sessionController.isCurrentGeneration(gen)) {
        _osdVisibleVN.value = false;
        _update(() {
          _discMenuInteractive = true;
          _discMenuPinned = true;
        });
      }
      await _attachDiscMenuActiveObserver();
      _externalSubtitleRegistry.clearForMediaReopen();
      await _player.open(Media(menuCfg.mpvUri), play: true);
    }
  }
}
