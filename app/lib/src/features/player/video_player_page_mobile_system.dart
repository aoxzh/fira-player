// Mobile fullscreen system chrome (immersiveSticky / edgeToEdge), orientation
// lock toggle, Android device controls (AudioManager volume, BatteryManager,
// API 33+ notification permission), PopScope back guard, PiP sourceRectHint,
// and async MediaSession poster artwork resolution.

part of 'video_player_page.dart';

/// Deterministic outcome for a system/predictive Back press inside [VideoPlayerPage].
enum PlayerBackAction {
  /// Screen Lock is active: refuse to pop and show lock reminder feedback.
  blockLocked,

  /// Desktop PiP overlay is active: exit PiP instead of closing the player.
  exitDesktopPip,

  /// Mobile/TV HUD/OSD is currently visible: dismiss OSD before exiting.
  dismissOsd,

  /// TV double-back confirmation guard must approve before exiting.
  tvDoubleBackGuard,

  /// Safe to stop playback and pop the player route.
  exitPlayer,
}

/// Pure resolver for [PopScope] / system Back handling in [VideoPlayerPage].
///
/// Priority order:
/// 1. Screen Lock ALWAYS blocks Back (never exits playback while locked).
/// 2. Desktop PiP exits PiP mode first.
/// 3. Open HUD/OSD on TV or mobile dismisses OSD first (unless playback ended or errored).
/// 4. On TV, delegates to the 2-second double-Back guard.
/// 5. Otherwise exits playback cleanly.
PlayerBackAction resolvePlayerBackAction({
  required bool locked,
  required bool osdVisible,
  required bool isTv,
  required bool isMobile,
  bool isDesktopPipActive = false,
  bool isPlaybackEndedOrError = false,
}) {
  if (locked) return PlayerBackAction.blockLocked;
  if (isDesktopPipActive) return PlayerBackAction.exitDesktopPip;
  if (osdVisible && !isPlaybackEndedOrError && (isTv || isMobile)) {
    return PlayerBackAction.dismissOsd;
  }
  if (isTv && !isPlaybackEndedOrError) {
    return PlayerBackAction.tvDoubleBackGuard;
  }
  return PlayerBackAction.exitPlayer;
}

extension _VideoPlayerMobileSystem on _VideoPlayerPageState {
  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  void _initMobileSystemControls() {
    if (_isMobilePlatform) {
      unawaited(_enterMobileImmersiveSticky());
    }
    if (_androidDevice.isAndroid) {
      unawaited(_androidDevice.requestNotificationPermission());
      unawaited(_initAndroidHardwareVolume());
      unawaited(_refreshAndroidBatteryStatus());
      _batteryPollTimer?.cancel();
      _batteryPollTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => unawaited(_refreshAndroidBatteryStatus()),
      );
    }
  }

  Future<void> _enterMobileImmersiveSticky() async {
    if (!_isMobilePlatform || _teardown.isDisposed) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } catch (_) {}
  }

  Future<void> _restoreMobileSystemUiOnDispose() async {
    if (!_isMobilePlatform) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } catch (_) {}
    try {
      await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]);
    } catch (_) {}
  }

  void _handleMobileLifecycleResumed() {
    if (_teardown.isDisposed || !mounted) return;
    if (_isMobilePlatform && !_androidPip.isInPipMode.value) {
      unawaited(_enterMobileImmersiveSticky());
    }
    if (_androidDevice.isAndroid) {
      unawaited(_refreshAndroidBatteryStatus());
      unawaited(_syncAndroidHardwareVolumeFromSystem());
    }
  }

  Future<void> _toggleOrientationLock() async {
    if (_teardown.isDisposed || !mounted) return;
    final next = _orientationLock.next();
    unawaited(HapticFeedback.lightImpact());
    _update(() => _orientationLock = next);
    try {
      await SystemChrome.setPreferredOrientations(next.preferredOrientations);
    } catch (_) {}
    if (!mounted || _teardown.isDisposed) return;
    _showTransient(
      FiraTransientFeedback(
        icon: next.icon,
        label: next.localizedLabel(Localizations.localeOf(context)),
        accentColor: next == PlayerOrientationLock.auto
            ? FiraPalette.darkCinemaCyan
            : FiraPalette.darkAccent,
      ),
    );
    _scheduleHideOsd();
  }

  Future<void> _refreshAndroidBatteryStatus() async {
    if (_teardown.isDisposed || !_androidDevice.isAndroid) return;
    final raw = await _androidDevice.getBatteryStatus();
    if (_teardown.isDisposed || raw == null) return;
    _batteryStatusVN.value = AndroidBatteryStatus(
      level: raw.level,
      charging: raw.charging,
    );
  }

  Future<void> _initAndroidHardwareVolume() async {
    if (_teardown.isDisposed || !_androidDevice.isAndroid) return;
    final hw = await _androidDevice.getMediaVolume();
    if (_teardown.isDisposed || hw == null) return;
    _usesAndroidHardwareVolume = true;
    final combined = combineAndroidVolumeLevel(
      hardwareVolume: hw,
      currentSoftwareVolume: _volume,
    );
    _volume = combined;
    _volumeVN.value = combined;
  }

  Future<void> _syncAndroidHardwareVolumeFromSystem() async {
    if (_teardown.isDisposed || !_androidDevice.isAndroid) return;
    final hw = await _androidDevice.getMediaVolume();
    if (_teardown.isDisposed || hw == null) return;
    _usesAndroidHardwareVolume = true;
    final combined = combineAndroidVolumeLevel(
      hardwareVolume: hw,
      currentSoftwareVolume: _lastAppliedSoftwareVolume,
    );
    _volume = combined;
    _volumeVN.value = combined;
  }

  void _applyHybridVolumeLevel(double target, {bool showFeedback = false}) {
    final next = target.clamp(0.0, 200.0);
    _volume = next;
    _volumeVN.value = next;
    if (_usesAndroidHardwareVolume || _androidDevice.isAndroid) {
      final split = splitAndroidVolumeLevel(next);
      unawaited(
        _androidDevice.setMediaVolume(split.hardwareVolume).then((ok) {
          if (ok) {
            _usesAndroidHardwareVolume = true;
          } else if (!_teardown.isDisposed && !_usesAndroidHardwareVolume) {
            unawaited(_backendSetVolume(next));
          }
        }),
      );
      if ((split.softwareVolume - _lastAppliedSoftwareVolume).abs() > 0.25) {
        _lastAppliedSoftwareVolume = split.softwareVolume;
        unawaited(_backendSetVolume(split.softwareVolume));
      }
    } else {
      _lastAppliedSoftwareVolume = next;
      unawaited(_backendSetVolume(next));
    }
    if (showFeedback) {
      _showTransient(buildVolumeFeedback(next));
    }
  }

  /// Computes the current video surface rectangle in physical screen pixels for
  /// Android API 31+ `PictureInPictureParams.Builder.setSourceRectHint(Rect)`.
  Rect? _computeVideoSourceRectPhysicalPx() {
    if (!mounted || _teardown.isDisposed) return null;
    final renderObj = _videoSurfaceKey.currentContext?.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize || !renderObj.attached) {
      return null;
    }
    final size = renderObj.size;
    if (size.width <= 0 || size.height <= 0) return null;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final origin = renderObj.localToGlobal(Offset.zero);
    return Rect.fromLTWH(
      origin.dx * dpr,
      origin.dy * dpr,
      size.width * dpr,
      size.height * dpr,
    );
  }

  String? _resolveInitialArtworkUrl() {
    if (_isSensitivePlayback) return null;
    final direct = widget.artworkUrl?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    final cur = _queue?.currentItem;
    final poster = cur?.posterPath?.trim();
    if (poster != null && poster.isNotEmpty) return poster;
    final backdrop = cur?.backdropPath?.trim();
    if (backdrop != null && backdrop.isNotEmpty) return backdrop;
    return null;
  }

  Future<void> _fetchMediaSessionArtworkIfNeeded() async {
    if (_teardown.isDisposed ||
        _isSensitivePlayback ||
        (_resolvedArtworkUrl?.isNotEmpty ?? false) ||
        widget.target.itemId <= 0) {
      return;
    }
    try {
      final detail = await _core.getMediaDetail(widget.target.itemId);
      if (_teardown.isDisposed || detail == null) return;
      final candidate = (detail.summary.posterPath?.trim().isNotEmpty ?? false)
          ? detail.summary.posterPath!.trim()
          : (detail.summary.backdropPath?.trim().isNotEmpty ?? false)
              ? detail.summary.backdropPath!.trim()
              : null;
      if (candidate == null || candidate.isEmpty) return;
      _resolvedArtworkUrl = candidate;
      _syncPlatformMediaSession(force: true, artworkUrl: candidate);
    } catch (_) {}
  }

  void _showLockedBackReminder() {
    unawaited(HapticFeedback.lightImpact());
    _revealLockHint();
    if (!mounted) return;
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    final label = switch (locale.languageCode) {
      'zh' when isHant => '螢幕已鎖定，請先解鎖再退出',
      'zh' => '屏幕已锁定，请先解锁再退出',
      'ja' => '画面ロック中です。解除してから終了してください',
      _ => 'Screen locked — unlock to exit',
    };
    _showTransient(
      FiraTransientFeedback(
        icon: Icons.lock_rounded,
        label: label,
        accentColor: FiraPalette.darkFlameGold,
      ),
    );
  }

  Future<void> _handlePopScopeBack(bool didPop, {required bool isTv}) async {
    if (didPop) {
      _stopAndSilenceSync();
      return;
    }
    final action = resolvePlayerBackAction(
      locked: _locked,
      osdVisible: _osdVisibleVN.value && !_discMenuInteractive,
      isTv: isTv,
      isMobile: _isMobilePlatform,
      isDesktopPipActive: _desktopPlatform.isPipActive,
      isPlaybackEndedOrError:
          _playbackEndedVN.value || _playbackErrorVN.value != null,
    );
    switch (action) {
      case PlayerBackAction.blockLocked:
        _showLockedBackReminder();
      case PlayerBackAction.exitDesktopPip:
        await _desktopPlatform.exitDesktopPip();
      case PlayerBackAction.dismissOsd:
        _hideTimer?.cancel();
        _osdVisibleVN.value = false;
      case PlayerBackAction.tvDoubleBackGuard:
        if (_shouldAllowImmediateTvExit()) {
          await _exitPlayer();
        }
      case PlayerBackAction.exitPlayer:
        await _exitPlayer();
    }
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    final primary = FocusManager.instance.primaryFocus;
    final hasOsdButtonFocus = primary != null &&
        primary != _focusNode &&
        _focusNode.descendants.contains(primary);
    return dispatchPlayerKeyShortcut(
      event,
      locked: _locked,
      osdVisible: _osdVisibleVN.value && !_locked,
      hasOsdButtonFocus: hasOsdButtonFocus,
      enableOsdArrowFocusTraversal: context.uiProfile.isTv,
      onShowOsd: _revealOsd,
      onOsdInteraction: _scheduleHideOsd,
      onMediaPlay: () {
        unawaited(_backendPlay());
        _syncPlay.sendPlay(_positionVN.value);
        _revealOsd();
      },
      onMediaPause: () {
        unawaited(_backendPause());
        _syncPlay.sendPause(_positionVN.value);
        _revealOsd();
      },
      onToggleStatsHud: _toggleStatsHud,
      onToggleLock: _toggleScreenLock,
      onExit: () => unawaited(_handleExit()),
      onRevealLockHint: _revealLockHint,
      onPlayOrPause: () {
        _togglePlayPauseWithSyncPlay();
        _revealOsd();
      },
      onSeekRelative: (d) {
        _seekRelative(d);
        _revealOsd();
      },
      onVolumeDelta: (d) => _setVolumeLevel(_volume + d),
      onToggleMute: _toggleMute,
      onToggleDanmaku: () => _update(
        () => _danmakuConfig = _danmakuConfig.copyWith(
          enabled: !_danmakuConfig.enabled,
        ),
      ),
      onSkipActiveSegment: () {
        final seg =
            _skipSegments.where((s) => s.contains(_positionVN.value)).firstOrNull;
        if (seg != null) {
          _commitUserSeek(seg.end);
        } else {
          unawaited(_captureScreenshot());
        }
      },
      onNextEpisode: _zapNext,
      onPreviousEpisode: _zapPrevious,
      onPreviousChannel: _zapPrevious,
      onNextChannel: _zapNext,
      onToggleFullscreen: () => unawaited(_toggleFullscreen()),
      onCaptureScreenshot: () => unawaited(_captureScreenshot()),
      onStepSpeed: _stepSpeed,
      onStepFrame: (fwd) => unawaited(
        _isMedia3Active
            ? _androidMedia3!.stepFrame(forward: fwd)
            : MpvEngineConfigurator.stepFrame(_player, forward: fwd),
      ),
      discMenuInteractiveMode: _discMenuInteractive,
      onOpenDiscTopMenu: _hasOpticalDiscSupport
          ? () => unawaited(_openOrToggleInteractiveDiscMenu(popup: false))
          : null,
      onOpenDiscPopupMenu: (widget.opticalDisc != null ||
              widget.target.uri.toLowerCase().startsWith('bd://'))
          ? () => unawaited(_openOrToggleInteractiveDiscMenu(popup: true))
          : null,
      onDiscNavKey: (cmd) =>
          unawaited(MpvInteractiveDiscNav.sendCommand(_player, cmd)),
      onResetSpeed: _resetPlaybackSpeed,
      onSubDelayDelta: _adjustSubDelayBy,
      onAudioDelayDelta: _adjustAudioDelayByV042,
      onSubSeekRelative: (d) => unawaited(_seekRelativeSubtitleLineV042(d)),
      onCycleAbLoop: _cycleAbLoopV042,
      onOpenBookmarks: _openBookmarksSheetV042,
      onToggleAlwaysOnTop: () => unawaited(_toggleAlwaysOnTopV042()),
      onRotateVideo: _rotateVideo90V042,
      onPanStep: _handlePanStepHotkeyV042,
      onPanReset: _resetVideoPanV042,
      onCycleAudioTrack: _cycleAudioTrack,
      onCycleSubtitleTrack: _cycleSubtitleTrack,
      onQuickShaderSlot: _applyQuickShaderSlot,
      onOpenShortcuts: _openShortcutsSheet,
      onOpenChapters: _chapters.isNotEmpty ? _openChaptersSheet : null,
      onFlashTimeHud: _flashTimeHud,
      onOpenQueue: (_queue?.items.isNotEmpty ?? false) ? _openQueueDrawer : null,
      customBindings: ref.read(playerHotkeyBindingsProvider),
      seekStep: ref.read(playerGesturePrefsProvider).doubleTapSeekDuration,
    );
  }

  void _cycleSubtitleTrack() {
    final list = <SubtitleTrack>[
      ..._tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no'),
      SubtitleTrack.no(),
    ];
    if (list.isEmpty) return;
    final curIdx = list.indexWhere((t) => t.id == _activeTrack.subtitle.id);
    final next = list[(curIdx + 1) % list.length];
    unawaited(_selectSubtitleTrack(next));
    final l10n = AppLocalizations.of(context);
    _showTransient(FiraTransientFeedback(
      icon: Icons.subtitles_rounded,
      label: next.id == 'no'
          ? l10n.playerSubtitlesOff
          : (next.title ?? next.language ?? 'Sub #${next.id}'),
      accentColor: FiraPalette.darkFlameGold,
    ));
  }

  void _applyQuickShaderSlot(int slot) {
    final target = switch (slot) {
      1 => FiraShaderPreset.anime4kFast,
      2 => FiraShaderPreset.anime4kBalanced,
      3 => FiraShaderPreset.cinemaSharpen,
      _ => FiraShaderPreset.off,
    };
    final next = (slot > 0 && _shaderPreset == target) ? FiraShaderPreset.off : target;
    _update(() => _shaderPreset = next);
    _persistEngineSettings((s) => s.copyWith(shaderPreset: next));
    unawaited(_applyShaderPreset());
    final isZhLocale = Localizations.localeOf(context).languageCode == 'zh';
    _showTransient(FiraTransientFeedback(
      icon: Icons.auto_awesome_rounded,
      label: shaderPresetLabel(next, isZhLocale),
      accentColor: FiraPalette.darkFlameGold,
    ));
  }
}
