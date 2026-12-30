// SPDX-License-Identifier: MPL-2.0
// Error retry and software-decode reopen helpers split out of
// `video_player_page_native_backend.dart` to stay under the 1000-line guard.

part of 'video_player_page.dart';

extension _VideoPlayerRecovery on _VideoPlayerPageState {
  Future<void> _retryPlaybackFromError() async {
    if (_teardown.isDisposed || !mounted) return;
    _resetTrackRestoreState(clearPostSwitchTracks: true, clearDv5Flags: true);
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
      final selectedExtSubUri = _androidMedia3!.externalSubtitleUriForTrack(
        _activeTrack.subtitle,
      );
      await _androidMedia3!.open(
        uri: _activeStreamUri,
        httpHeaders: _activeHttpHeaders,
        start: resumePos,
        autoPlay: _desiredPlaying,
        externalSubtitles: _mergedExternalSubtitles,
        allowInsecureTls: allowInsecureTls,
        audioPassthroughMode:
            ref.read(playerEngineSettingsProvider).effectiveAudioPassthroughMode,
        initialAudioIndex: _currentAudioIndexForReopen(),
        initialSubtitleIndex: selectedExtSubUri != null
            ? null
            : _currentSubtitleIndexForReopen(),
        selectedExternalSubUri: selectedExtSubUri,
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
      autoPlay: _desiredPlaying,
      isMounted: () => mounted,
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
      autoPlay: _desiredPlaying,
      isMounted: () => mounted,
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
}
