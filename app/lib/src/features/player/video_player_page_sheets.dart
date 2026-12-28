// 播放器底部抽屉/面板动作（音轨、字幕、弹幕、引擎设置、线路切换与画质切换），拆分自 video_player_page.dart。

part of 'video_player_page.dart';

final Expando<NextEpisodePrefetchCoordinator> _playerPrefetchCoordinators =
    Expando<NextEpisodePrefetchCoordinator>('fira_next_ep_prefetch');

extension _VideoPlayerSheets on _VideoPlayerPageState {
  NextEpisodePrefetchCoordinator get _nextEpisodePrefetch =>
      _playerPrefetchCoordinators[this] ??= NextEpisodePrefetchCoordinator();

  bool get _hasOpticalDiscSupport =>
      widget.opticalDisc != null ||
      widget.target.uri.toLowerCase().startsWith('bd://') ||
      widget.target.uri.toLowerCase().startsWith('dvd://');

  void _hydrateLocalPrefsFromEngine(PlayerEngineSettings s) {
    _videoFit = s.aspectRatio == FiraAspectRatioPreset.fill
        ? FiraVideoFit.fill
        : s.defaultVideoFit;
    _autoSkipIntro = s.autoSkipIntro;
    _speed = s.rememberSpeed ? s.lastPlaybackSpeed : 1.0;
    _shaderPreset = s.shaderPreset;
    _shaderOnlySub4k = s.shaderOnlySub4k;
    _audioEnhance = PlayerAudioEnhanceState(
      gainPercent: s.audioGainPercent,
      nightModeDrc: s.audioNightModeDrc,
      voiceBoost: s.audioVoiceBoost,
    );
    if (_audioEnhance.clampedGain > 100.5) {
      _volume = _audioEnhance.clampedGain;
      _volumeVN.value = _volume;
    }
  }

  void _persistEngineSettings(
    PlayerEngineSettings Function(PlayerEngineSettings current) transform,
  ) {
    final current = ref.read(playerEngineSettingsProvider);
    unawaited(
      ref.read(playerEngineSettingsProvider.notifier).update(transform(current)),
    );
  }

  void _initAndroidBrightness() {
    if (!_androidBrightness.isAndroid) return;
    unawaited(_androidBrightness.initialize().then((initial) {
      if (!mounted || _teardown.isDisposed || initial == null) return;
      _update(() {
        _usesNativeBrightness = true;
        _brightness = initial;
        _brightnessVN.value = initial;
      });
    }));
  }

  void _onBrightnessGestureChanged(double b) {
    _brightness = b;
    _brightnessVN.value = b;
    if (_usesNativeBrightness) {
      unawaited(_androidBrightness.setBrightness(b));
    }
  }

  void _onPinchZoomChanged(double nextZoom) {
    final prevPct = (_videoZoom * 100).round();
    final nextPct = (nextZoom * 100).round();
    _videoZoom = nextZoom;
    unawaited(_backendSetZoom(nextZoom));
    if (nextPct != prevPct) _update(() {});
  }

  void _onPinchZoomEnd(double finalZoom) {
    if ((finalZoom - 1.0).abs() < 0.06) {
      unawaited(HapticFeedback.lightImpact());
      _resetVideoZoom();
    } else {
      _update(() => _videoZoom = finalZoom);
    }
  }

  void _resetVideoZoom() {
    _update(() => _videoZoom = 1.0);
    unawaited(_backendSetZoom(1.0));
  }

  void _toggleFitCrop() {
    final nextFit = _videoFit == FiraVideoFit.cover
        ? FiraVideoFit.contain
        : FiraVideoFit.cover;
    _update(() {
      _videoFit = nextFit;
      _videoZoom = 1.0;
    });
    _backendSyncBoxFit(nextFit);
    unawaited(_backendSetZoom(1.0));
    _persistEngineSettings((s) => s.copyWith(defaultVideoFit: nextFit));
    final l10n = AppLocalizations.of(context);
    _showTransient(FiraTransientFeedback(
      icon: nextFit == FiraVideoFit.cover
          ? Icons.crop_free_rounded
          : Icons.fit_screen_rounded,
      label: videoFitLabel(nextFit, l10n),
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }

  void _onVideoEqChanged(FiraVideoEqState eq) {
    _update(() => _videoEq = eq);
    unawaited(MpvEngineConfigurator.applyVideoEq(_player, eq));
  }

  void _maybePrefetchNextEpisode(Duration pos) {
    if (_teardown.isDisposed || !mounted || _switchingEpisode || _autoNextDismissed || _discMenuInteractive || _androidPip.isInPipMode.value) return;
    final queue = _queue;
    final nextIdx = queue?.nextIndex;
    final nextItem = queue?.nextItem;
    if (queue == null || nextIdx == null || nextItem == null) return;
    final coord = _nextEpisodePrefetch;
    if (coord.prefetchedMediaId == nextItem.id && coord.prefetchedIndex == nextIdx) return;
    final trigger = evaluateUpNextTrigger(
      nextItem: nextItem, position: pos, duration: _durationVN.value,
      skipSegments: _skipSegments, chapters: _chapters,
      dismissed: _autoNextDismissed, isInPipMode: _androidPip.isInPipMode.value,
      isDiscMenuActive: _discMenuInteractive, isLocked: _locked,
    );
    if (!trigger.shouldShow) return;
    coord.triggerIfNeeded(
      nextIndex: nextIdx, nextMediaId: nextItem.id,
      resolver: () async {
        if (_teardown.isDisposed || !mounted) return null;
        if (widget.onResolveQueueEpisode != null) return widget.onResolveQueueEpisode!(nextIdx);
        final t = await _core.resolvePlayback(nextItem.id);
        return t == null ? null : (t, widget.httpHeaders);
      },
    );
  }

  Future<void> _playQueuedEpisode(int nextIndex) async {
    final queue = _queue;
    if (queue == null || _switchingEpisode || _teardown.isDisposed || nextIndex < 0 || nextIndex >= queue.items.length) return;
    _switchingEpisode = true; _autoNextTimer?.cancel();
    final nextMediaId = queue.items[nextIndex].id;
    try {
      final prefetchedFuture = _nextEpisodePrefetch.takeFor(nextIndex: nextIndex, nextMediaId: nextMediaId);
      await _persistProgress();
      if (_teardown.isDisposed || !mounted) { _nextEpisodePrefetch.cancelAndClear(); return; }
      FiraPlaybackTarget? target;
      Map<String, String>? nextHeaders = widget.httpHeaders;
      final prefetched = await prefetchedFuture;
      if (prefetched != null) {
        target = prefetched.$1; nextHeaders = prefetched.$2;
      } else if (widget.onResolveQueueEpisode != null) {
        final resolved = await widget.onResolveQueueEpisode!(nextIndex);
        target = resolved?.$1; nextHeaders = resolved?.$2;
      } else {
        target = await _core.resolvePlayback(nextMediaId);
      }
      if (target == null || !mounted || _teardown.isDisposed) { _switchingEpisode = false; return; }
      _handingOffToReplacement = true;
      _stopAndSilenceSync();
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target!, queue: queue.jumpToIndex(nextIndex), httpHeaders: nextHeaders,
          routes: widget.routes, initialRouteIndex: widget.initialRouteIndex,
          onResolveRouteEpisode: widget.onResolveRouteEpisode,
          onResolveQueueEpisode: widget.onResolveQueueEpisode,
          onRequestTrickplayFrame: widget.onRequestTrickplayFrame,
          onPreviousChannel: widget.onPreviousChannel, onNextChannel: widget.onNextChannel,
          fullscreenController: _fullscreen, androidPipController: _androidPip,
        ),
      ));
    } catch (_) {
      _nextEpisodePrefetch.cancelAndClear();
      _switchingEpisode = false;
    }
  }

  Future<void> _captureScreenshot() async {
    final locale = Localizations.localeOf(context);
    final includeSubs =
        ref.read(playerGesturePrefsProvider).screenshotIncludeSubtitles;
    final feedback = await capturePlayerScreenshotFeedback(
      player: _player,
      title: widget.target.title,
      locale: locale,
      includeSubtitles: includeSubs,
    );
    if (feedback != null && mounted) _showTransient(feedback);
  }

  void _markCurrentAsIntro() {
    final seg = createManualIntroSegment(_positionVN.value, _durationVN.value);
    _update(() {
      _skipSegments = [..._skipSegments.where((s) => s.kind != FiraSkipSegmentKind.intro), seg];
    });
    if (widget.target.itemId > 0 && !isIsolatedNsfwItemUid(widget.target.itemUid)) {
      unawaited(persistManualIntroSegment(
        core: ref.read(firaCoreProvider), itemId: widget.target.itemId, segment: seg,
      ));
    }
    _showTransient(FiraTransientFeedback(
      icon: Icons.flag_rounded, label: AppLocalizations.of(context).skipIntroButton,
      subtitle: '${formatPlayerDuration(seg.start)}–${formatPlayerDuration(seg.end)}',
      accentColor: FiraPalette.darkFlameGold,
    ));
  }

  void _markRemainingAsOutro() {
    final dur = _durationVN.value > Duration.zero
        ? _durationVN.value
        : Duration(milliseconds: widget.target.durationMs);
    final pos = _positionVN.value;
    if (dur <= Duration.zero || pos >= dur) return;
    final remainingSec = (dur - pos).inSeconds;
    final maxAllowedSec = (dur.inSeconds - _seriesSkipPref.introSec - 1).clamp(1, 300);
    final outroSec = remainingSec.clamp(1, maxAllowedSec);
    _onSeriesSkipPrefChanged(_seriesSkipPref.copyWith(outroSec: outroSec));
    _showTransient(FiraTransientFeedback(
      icon: Icons.outlined_flag_rounded,
      label: AppLocalizations.of(context).skipOutroButton,
      subtitle: '${outroSec}s',
      accentColor: FiraPalette.darkFlameGold,
    ));
  }

  Future<void> _toggleMiniWindow() async {
    await _miniWindow.toggleMiniMode();
    if (mounted) _update(() {});
  }

  void _openProControlsSheet() => _openModalWithOsdHold(showPlayerProControlsModal(
    context,
    getAbRepeat: () => _abRepeat, getVideoTransform: () => _videoTransform,
    getAudioEnhance: () => _audioEnhance, getIsMiniWindow: () => _miniWindow.isMiniMode,
    canMiniWindow: _miniWindow.isSupported, getAutoSkipIntro: () => _autoSkipIntro,
    onAutoSkipIntroChanged: (v) {
      _update(() => _autoSkipIntro = v);
      _persistEngineSettings((s) => s.copyWith(autoSkipIntro: v));
    },
    onSetPointA: () => _update(() => _abRepeat = _abRepeat.setA(_positionVN.value)),
    onSetPointB: () => _update(() => _abRepeat = _abRepeat.setB(_positionVN.value)),
    onClearAb: () => _update(() => _abRepeat = _abRepeat.clear()),
    onTransformChanged: (next) => _update(() => _videoTransform = next),
    onAudioEnhanceChanged: (next) {
      _update(() { _audioEnhance = next; _volume = next.clampedGain; _volumeVN.value = _volume; });
      _persistEngineSettings((s) => s.copyWith(
        audioGainPercent: next.clampedGain,
        audioNightModeDrc: next.nightModeDrc,
        audioVoiceBoost: next.voiceBoost,
      ));
      if (_isMedia3Active) {
        unawaited(_backendSetVolume(_volume));
      } else {
        unawaited(MpvProControls.applyAudioEnhance(
          _player, next, includeLoudnorm: ref.read(playerEngineSettingsProvider).audioLoudnorm,
        ));
      }
    },
    onToggleMiniWindow: () => unawaited(_toggleMiniWindow()),
  ));

  void _toggleStatsHud() {
    final next = !_showStatsHud;
    _update(() => _showStatsHud = next);
    _telemetryTimer?.cancel();
    if (next) {
      unawaited(_refreshTelemetry());
      _telemetryTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) => unawaited(_refreshTelemetry()));
    }
  }

  Future<void> _refreshTelemetry() async {
    if (!mounted || !_showStatsHud || _isMedia3Active) return;
    final snapshot = await MpvEngineConfigurator.queryTelemetry(_player);
    if (mounted && _showStatsHud && !_isMedia3Active) _telemetryVN.value = snapshot;
  }

  void _onConnectTick() {
    if (!mounted) return;
    final cs = ref.read(connectRuntimeProvider);
    if (!cs.started || !cs.settings.allowControl || (cs.devices.isEmpty && cs.controllers.isEmpty)) return;
    unawaited(reportPlayerConnectState(
      core: ref.read(firaCoreProvider), target: widget.target, playing: _playing,
      position: _positionVN.value, duration: _durationVN.value,
      volume: _volume.clamp(0.0, 100.0), queue: _queue,
    ));
    unawaited(_pollConnectCommands());
  }

  Future<void> _pollConnectCommands() async {
    if (!mounted) return;
    try {
      for (final cmd in await ref.read(firaCoreProvider).connectPollCommands()) {
        if (!mounted) return;
        if (_isMedia3Active) {
          if (cmd.kind == 'play') {
            await _backendPlay();
            continue;
          }
          if (cmd.kind == 'pause') {
            await _backendPause();
            continue;
          }
          if (cmd.kind == 'toggle') {
            await _backendPlayOrPause();
            continue;
          }
          if (cmd.kind == 'seek' && cmd.positionMs != null) {
            await _backendSeek(
              Duration(milliseconds: cmd.positionMs!.clamp(0, 1 << 40)),
            );
            continue;
          }
        }
        await applyPlayerConnectCommand(
          cmd: cmd, player: _player,
          onStop: () { if (mounted) unawaited(_exitPlayer()); },
          onSetVolume: _setVolumeLevel,
          onNext: _zapNext,
          onPrevious: _zapPrevious,
          onSeekRelative: (delta) { _seekRelative(delta); _revealOsd(); },
          onToggleMute: _toggleMute,
          onToggleFullscreen: () => unawaited(_toggleFullscreen()),
          onSetSpeed: (s) => _setPlaybackSpeed(s, showFeedback: true),
          onCycleAudio: _cycleAudioTrackFromRemote,
          onCycleSubtitle: _cycleSubtitleTrackFromRemote,
          onDpad: _handleRemoteDpad,
          onSendText: _handleRemoteText,
          onOpenQueueTarget: (next, autoPlay) async {
            if (!mounted) return;
            _handingOffToReplacement = true;
            _stopAndSilenceSync();
            await Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(
                target: next, autoPlay: autoPlay,
                fullscreenController: _fullscreen, androidPipController: _androidPip,
              )),
            );
          },
        );
      }
    } catch (_) {}
  }

  void _cycleAudioTrackFromRemote() {
    final realTracks = _tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    if (realTracks.isEmpty) return;
    final currentIdx = realTracks.indexWhere((t) => t.id == _activeTrack.audio.id);
    final next = realTracks[(currentIdx + 1) % realTracks.length];
    _userChangedAudioTrack = true; _media3InitialTrackApplier?.markUserAudioChanged();
    _activeTrack = _activeTrack.copyWith(audio: next);
    _saveTrackPreferences();
    unawaited(_backendSelectAudioTrack(next));
    _showTransient(FiraTransientFeedback(
      icon: Icons.audiotrack_rounded,
      label: next.title ?? next.language ?? next.id,
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }

  void _cycleSubtitleTrackFromRemote() {
    final realTracks = _tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final options = <SubtitleTrack>[...realTracks, SubtitleTrack.no()];
    final currentIdx = options.indexWhere((t) => t.id == _activeTrack.subtitle.id);
    final next = options[(currentIdx + 1) % options.length];
    unawaited(_selectSubtitleTrack(next));
    final l10n = AppLocalizations.of(context);
    _showTransient(FiraTransientFeedback(
      icon: Icons.subtitles_rounded,
      label: next.id == 'no' ? l10n.playerSubtitlesOff : (next.title ?? next.language ?? next.id),
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }

  void _handleRemoteDpad(String kind) {
    if (_discMenuInteractive) {
      final nav = switch (kind) {
        'dpad_up' => BlurayDiscNavCommand.up,
        'dpad_down' => BlurayDiscNavCommand.down,
        'dpad_left' => BlurayDiscNavCommand.left,
        'dpad_right' => BlurayDiscNavCommand.right,
        'dpad_select' => BlurayDiscNavCommand.select,
        'back' => BlurayDiscNavCommand.prev,
        'menu' => BlurayDiscNavCommand.menu,
        _ => null,
      };
      if (nav != null) unawaited(MpvInteractiveDiscNav.sendCommand(_player, nav));
      return;
    }
    switch (kind) {
      case 'dpad_left':
        _seekRelative(const Duration(seconds: -10));
        _revealOsd();
      case 'dpad_right':
        _seekRelative(const Duration(seconds: 10));
        _revealOsd();
      case 'dpad_up':
        _setVolumeLevel(_volume + 5.0);
        _revealOsd();
      case 'dpad_down':
        _setVolumeLevel(_volume - 5.0);
        _revealOsd();
      case 'dpad_select':
        _handleDoubleTapPlayPause();
      case 'back':
        unawaited(_handleExit());
      case 'menu':
        if (_osdVisibleVN.value) {
          _hideTimer?.cancel();
          _osdVisibleVN.value = false;
        } else {
          _revealOsd();
        }
    }
  }

  void _handleRemoteText(String text) {
    final jumped = parseRemoteJumpTimestamp(text);
    if (jumped != null) {
      final dur = _durationVN.value;
      final clamped = dur > Duration.zero && jumped > dur ? dur : jumped;
      unawaited(_backendSeek(clamped));
      final l10n = AppLocalizations.of(context);
      _showTransient(FiraTransientFeedback(
        icon: Icons.schedule_rounded,
        label: l10n.playerRemoteJump(text),
        accentColor: FiraPalette.darkCinemaCyan,
      ));
      return;
    }
    _showTransient(FiraTransientFeedback(
      icon: Icons.keyboard_rounded,
      label: text,
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }

  void _openOnlineSubtitleSheet() => _openModalWithOsdHold(showPlayerOnlineSubtitleSheet(
    context,
    core: _core,
    itemId: widget.target.itemId,
    initialTitle: widget.target.title,
    target: widget.target,
    localMediaUri: widget.opticalDisc?.discPath,
    onSubtitleReady: (track) => unawaited(_selectSubtitleTrack(track)),
    onSubtitleMount: _mountDownloadedOnlineSubtitle,
  ));

  Future<void> _openAiBilingualTranslateDialog() async {
    final feedback = await runAiBilingualSubtitleAction(
      context: context,
      player: _player,
      core: _core,
      externalSubtitles: widget.target.externalSubtitles,
      focusPosition: _positionVN.value,
    );
    if (feedback != null && mounted) _showTransient(feedback);
  }

  void _initAndroidPip() {
    _androidPip.isInPipMode.addListener(_onAndroidPipModeChanged);
    _androidPip.onPipAction = _handleAndroidPipAction;
    if (!_androidPip.isAndroid) return;
    unawaited(_androidPip.initialize().then((supported) {
      if (mounted && !_teardown.isDisposed && supported != _androidPipSupported) {
        _update(() => _androidPipSupported = supported);
      }
      if (supported) _syncAndroidAutoPip();
    }));
  }

  void _handleAndroidPipAction(String action) {
    if (_teardown.isDisposed) return;
    switch (action) {
      case 'play_pause':
        unawaited(_backendPlayOrPause());
      case 'rewind':
        _seekRelative(const Duration(seconds: -10));
      case 'forward':
        _seekRelative(const Duration(seconds: 10));
    }
  }

  void _onAndroidPipModeChanged() {
    if (!mounted || _teardown.isDisposed) return;
    if (_androidPip.isInPipMode.value) {
      _osdVisibleVN.value = false;
    }
  }

  void _syncAndroidAutoPip() {
    if (!_androidPipSupported || _teardown.isDisposed) return;
    unawaited(_androidPip.setAutoPipEnabled(
      enabled: _playing && !_discMenuInteractive,
      aspectWidth: _videoWidth,
      aspectHeight: _videoHeight,
      playing: _playing,
      sourceRectHint: _computeVideoSourceRectPhysicalPx(),
    ));
  }

  Future<void> _enterAndroidPip() async {
    if (!_androidPipSupported || _teardown.isDisposed) return;
    _osdVisibleVN.value = false;
    await _androidPip.enterPip(
      aspectWidth: _videoWidth,
      aspectHeight: _videoHeight,
      playing: _playing,
      sourceRectHint: _computeVideoSourceRectPhysicalPx(),
    );
  }

  void _maybeTriggerScrobble(Duration pos) {
    _maybePrefetchNextEpisode(pos);
    final durMs = _durationVN.value.inMilliseconds > 0
        ? _durationVN.value.inMilliseconds : widget.target.durationMs;
    if (durMs <= 0 || widget.target.itemId <= 0) return;
    final dur = Duration(milliseconds: durMs);
    if (!_scrobbleGuard.shouldTrigger(itemId: widget.target.itemId, position: pos, duration: dur)) return;
    unawaited(_scrobbleGuard.maybeScrobble(core: _core, itemId: widget.target.itemId, position: pos, duration: dur));
  }

  void _openModalWithOsdHold(Future<void> modal) { _hideTimer?.cancel(); modal.whenComplete(_scheduleHideOsd); }

  void _openChaptersSheet() => _openModalWithOsdHold(showPlayerChaptersModal(
    context, chapters: _chapters, currentPosition: _positionVN.value,
    onSeek: (pos) => unawaited(_backendSeek(pos)),
  ));

  void _openQueueDrawer() {
    if (_queue == null || _queue!.items.isEmpty) return;
    _openModalWithOsdHold(showPlayerQueueDrawer(
      context, getQueue: () => _queue!,
      onJumpToIndex: (index) { if (index != _queue?.currentIndex) unawaited(_playQueuedEpisode(index)); },
      onToggleShuffle: () => _update(() => _queue = _queue?.toggleShuffle()),
      onCycleLoopMode: () => _update(() => _queue = _queue?.cycleLoopMode()),
      onMoveItem: (oldIdx, newIdx) => _update(() => _queue = _queue?.moveItem(oldIdx, newIdx)),
    ));
  }

  void _openShortcutsSheet() {
    if (_shortcutsDialogOpen || !mounted) return;
    _shortcutsDialogOpen = true;
    _openModalWithOsdHold(showPlayerShortcutsDialog(context).whenComplete(() => _shortcutsDialogOpen = false));
  }

  void _openBlurayMenuSheet() => _openModalWithOsdHold(showBlurayMenuModal(
    context, player: _player, fallbackTitle: widget.target.title,
    uri: widget.target.uri, discMenu: widget.blurayMenu,
    onSelectPlaylist: widget.onResolveBlurayPlaylist == null ? null : (pl) => unawaited(_switchBlurayPlaylist(pl)),
    onSeekChapter: (pos) => unawaited(_backendSeek(pos)),
    onOpenInteractiveDiscMenu: _hasOpticalDiscSupport
        ? () => unawaited(_openOrToggleInteractiveDiscMenu(popup: false))
        : null,
  ));

  void _openRoutesSheet() => _openModalWithOsdHold(showPlayerRoutesAndEpisodesSheet(
    context, routes: widget.routes, activeRouteIndex: widget.initialRouteIndex,
    activeEpisodeIndex: widget.queue?.currentIndex ?? 0,
    onSelectEpisode: (r, e) => unawaited(_switchRouteEpisode(r, e)),
  ));

  void _openQualitySheet() => _openModalWithOsdHold(showPlayerQualitySheet(
    context, current: _qualityPreset, canTranscode: _playbackStreamInfo?.transcodable ?? false,
    streamInfo: _playbackStreamInfo, onSelected: (p) => unawaited(_applyQualityPreset(p)),
  ));
  Future<void> _loadPlaybackStreamInfo() async {
    final queried = await queryPlaybackStreamInfo(core: _core, uri: _activeStreamUri);
    if (mounted && !_teardown.isDisposed) _update(() => _playbackStreamInfo = queried ?? FiraPlaybackStreamInfo.fallbackForTarget(widget.target));
  }

  void _openDanmakuSheet() => _openModalWithOsdHold(showPlayerDanmakuModal(
    context, title: widget.target.title, loadedCount: _danmakuItems.length, config: _danmakuConfig,
    core: _core, itemId: widget.target.itemId,
    onConfigChanged: (cfg) => _update(() => _danmakuConfig = cfg),
    onItemsLoaded: (items) => _update(() {
      _danmakuItems = items; _danmakuConfig = _danmakuConfig.copyWith(enabled: true);
    }),
  ));

  void _openSubtitleStyleSheet() => _openModalWithOsdHold(showSubtitleStyleSheet(
    context,
    player: _player,
    activeSubtitleTrack: _activeTrack.subtitle,
    onConfigChanged: _backendApplySubtitleStyle,
  ));

  void _onSeriesSkipPrefChanged(SeriesSkipPreference next) {
    _update(() {
      _seriesSkipPref = next;
      _skipSegments = _computeSkipSegments();
    });
    if (isIsolatedNsfwItemUid(widget.target.itemUid)) return;
    final key = resolveSeriesSkipKey(target: widget.target, queue: widget.queue);
    unawaited(next.save(_core, key));
  }

  void _setAudioDelaySec(double sec) {
    _update(() => _audioDelaySec = sec);
    unawaited(_isMedia3Active
        ? _androidMedia3!.setAudioDelayMs((sec * 1000).round())
        : MpvEngineConfigurator.setDelays(_player, audioDelaySec: sec));
    _saveTrackPreferences();
  }

  void _setSubDelaySec(double sec) {
    _update(() => _subDelaySec = sec);
    unawaited(_isMedia3Active
        ? _androidMedia3!.setSubtitleDelayMs((sec * 1000).round())
        : MpvEngineConfigurator.setDelays(_player, subDelaySec: sec));
    _saveTrackPreferences();
  }

  void _openUnifiedCinemaDrawer([
    PlayerDrawerTab initialTab = PlayerDrawerTab.playback,
  ]) {
    final binding = _hasOpticalDiscSupport
        ? null
        : PlayerDrawerSkipMarkBinding(
            onMarkIntroHere: _markCurrentAsIntro,
            onMarkOutroHere: _markRemainingAsOutro,
          );
    PlayerDrawerSkipMarkBinding.active = binding;
    _openModalWithOsdHold(
      showPlayerUnifiedDrawer(
    context,
    player: _player,
    initialTab: initialTab,
    getSpeed: () => _speed,
    speedSteps: _VideoPlayerPageState._speedSteps,
    getAbRepeat: () => _abRepeat,
    sleepTimer: _sleepTimer,
    getSeriesSkip: () => _seriesSkipPref,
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
    onSecondarySubChanged: (id) => unawaited(_onSecondarySubChanged(id)),
    getSecondarySubPos: () => _secondarySubPos,
    getSecondarySubDelaySec: () => _secondarySubDelaySec,
    onSecondarySubPosChanged: _onSecondarySubPosChanged,
    onSecondarySubDelayChanged: _onSecondarySubDelayChanged,
    getIsMedia3Active: () => _isMedia3Active,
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
    onSelectSpeed: (s) => _setPlaybackSpeed(s, showFeedback: true),
    onSetPointA: () =>
        _update(() => _abRepeat = _abRepeat.setA(_positionVN.value)),
    onSetPointB: () =>
        _update(() => _abRepeat = _abRepeat.setB(_positionVN.value)),
    onClearAb: () => _update(() => _abRepeat = _abRepeat.clear()),
    onSeriesSkipChanged: _onSeriesSkipPrefChanged,
    onVideoZoomChanged: _onPinchZoomChanged,
    onVideoFitChanged: (fit) {
      _update(() => _videoFit = fit);
      _backendSyncBoxFit(fit);
      _persistEngineSettings((s) => s.copyWith(defaultVideoFit: fit));
    },
    onShaderPresetChanged: (preset) {
      _customShaderPath = null;
      _update(() => _shaderPreset = preset);
      _persistEngineSettings((s) => s.copyWith(shaderPreset: preset));
      unawaited(_applyShaderPreset());
    },
    onShaderOnlySub4kChanged: (v) {
      _update(() => _shaderOnlySub4k = v);
      _persistEngineSettings((s) => s.copyWith(shaderOnlySub4k: v));
      unawaited(_applyShaderPreset(customPath: _customShaderPath));
    },
    onSelectAudioTrack: (t) {
      _userChangedAudioTrack = true; _media3InitialTrackApplier?.markUserAudioChanged();
      _update(() => _activeTrack = _activeTrack.copyWith(audio: t));
      _saveTrackPreferences();
      unawaited(
        _backendSelectAudioTrack(t).then(
          (_) => Future<void>.delayed(
            const Duration(milliseconds: 250),
            _refreshStartupFormatBadges,
          ),
        ),
      );
    },
    onAudioDelayChanged: _setAudioDelaySec,
    onAudioEnhanceChanged: (next) {
      _update(() {
        _audioEnhance = next;
        _volume = next.clampedGain;
        _volumeVN.value = _volume;
      });
      _persistEngineSettings((s) => s.copyWith(
        audioGainPercent: next.clampedGain,
        audioNightModeDrc: next.nightModeDrc,
        audioVoiceBoost: next.voiceBoost,
      ));
      if (_isMedia3Active) {
        unawaited(_backendSetVolume(_volume));
      } else {
        final engine = ref.read(playerEngineSettingsProvider);
        unawaited(MpvEngineConfigurator.applyAudioOutput(
          _player,
          passthroughMode: engine.effectiveAudioPassthroughMode,
          channelMode: engine.audioChannelMode,
          enhance: next,
          loudnorm: engine.audioLoudnorm,
        ));
      }
    },
    onSelectSubtitleTrack: (t) {
      unawaited(_selectSubtitleTrack(t));
    },
    onSubDelayChanged: _setSubDelaySec,
    onEngineApplied: () {
      if (_shaderPreset != FiraShaderPreset.off ||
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
    onOpenQueue: (_queue?.items.isNotEmpty ?? false) ? _openQueueDrawer : null,
    onOpenAdvancedEngine: _openEngineSettingsSheet,
    onSearchOnlineSubtitles: _openOnlineSubtitleSheet,
    onAiTranslateBilingual: () => unawaited(_openAiBilingualTranslateDialog()),
    onOpenSubtitleStyleSheet: _openSubtitleStyleSheet,
      ).whenComplete(() {
        if (identical(PlayerDrawerSkipMarkBinding.active, binding)) {
          PlayerDrawerSkipMarkBinding.active = null;
        }
      }),
    );
  }

  void _openEngineSettingsSheet() => _openModalWithOsdHold(showPlayerEngineSettingsModal(
    context, player: _player,
    getVideoFit: () => _videoFit, getAudioDelaySec: () => _audioDelaySec,
    getSubDelaySec: () => _subDelaySec, getShaderPreset: () => _shaderPreset,
    getShaderOnlySub4k: () => _shaderOnlySub4k, getVideoEq: () => _videoEq, getVideoZoom: () => _videoZoom,
    onVideoFitChanged: (fit) {
      _update(() => _videoFit = fit);
      _backendSyncBoxFit(fit);
      _persistEngineSettings((s) => s.copyWith(defaultVideoFit: fit));
    },
    onAudioDelayChanged: _setAudioDelaySec,
    onSubDelayChanged: _setSubDelaySec,
    onShaderPresetChanged: (preset) {
      _customShaderPath = null; _update(() => _shaderPreset = preset);
      _persistEngineSettings((s) => s.copyWith(shaderPreset: preset));
      unawaited(_applyShaderPreset());
    },
    onShaderOnlySub4kChanged: (v) {
      _update(() => _shaderOnlySub4k = v);
      _persistEngineSettings((s) => s.copyWith(shaderOnlySub4k: v));
      unawaited(_applyShaderPreset(customPath: _customShaderPath));
    },
    onImportCustomShader: (p) { _customShaderPath = p; unawaited(_applyShaderPreset(customPath: p)); },
    onVideoEqChanged: _onVideoEqChanged, onResetZoom: _resetVideoZoom,
    onEngineApplied: () {
      if (_shaderPreset != FiraShaderPreset.off || (_customShaderPath?.isNotEmpty ?? false)) {
        unawaited(_applyShaderPreset(customPath: _customShaderPath));
      }
      if (_audioEnhance.hasFilters || _audioEnhance.clampedGain > 100.5) {
        unawaited(MpvProControls.applyAudioEnhance(
          _player, _audioEnhance, includeLoudnorm: ref.read(playerEngineSettingsProvider).audioLoudnorm,
        ));
      }
      unawaited(_refreshLiveTelemetryOnce());
      _onEngineSettingsSyncedInPlayer();
    },
    onOpenSubtitleStyle: _openSubtitleStyleSheet,
    onStepFrame: (fwd) => unawaited(_isMedia3Active
        ? _androidMedia3!.stepFrame(forward: fwd)
        : MpvEngineConfigurator.stepFrame(_player, forward: fwd)),
  ));

  Future<void> _switchBlurayPlaylist(BlurayPlaylistItem playlist) async {
    final resolver = widget.onResolveBlurayPlaylist;
    if (resolver == null || _switchingEpisode || _teardown.isDisposed) return;
    _switchingEpisode = true;
    try {
      final nextTarget = await resolver(playlist);
      if (nextTarget == null || !mounted || _teardown.isDisposed) {
        _switchingEpisode = false;
        return;
      }
      unawaited(AppDiagnosticLog.instance.info(
        'Player',
        'Switching Blu-ray playlist #${playlist.playlistId} (${playlist.title})',
      ));
      final prevMenu = widget.blurayMenu;
      final nextMenu = prevMenu == null
          ? null
          : BlurayDiscMenuData(
              discTitle: prevMenu.discTitle,
              hasHdmvMenu: prevMenu.hasHdmvMenu,
              hasBdjMenu: prevMenu.hasBdjMenu,
              isNativeBdUri: nextTarget.uri.toLowerCase().startsWith('bd://'),
              playlists: prevMenu.playlists,
              activePlaylistId: playlist.playlistId,
            );
      _handingOffToReplacement = true;
      _stopAndSilenceSync();
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: nextTarget,
          blurayMenu: nextMenu,
          opticalDisc: widget.opticalDisc?.copyWith(
            interactiveMenu: false,
            fallbackPlayableUri: nextTarget.uri,
          ),
          onResolveBlurayPlaylist: widget.onResolveBlurayPlaylist,
          httpHeaders: widget.httpHeaders,
          fullscreenController: _fullscreen,
        ),
      ));
    } catch (e) {
      unawaited(AppDiagnosticLog.instance.error('Player', 'Blu-ray title switch failed', e));
      _switchingEpisode = false;
    }
  }

  Future<void> _switchRouteEpisode(int routeIdx, int epIdx) async {
    final resolver = widget.onResolveRouteEpisode;
    if (resolver == null || _switchingEpisode || _teardown.isDisposed) return;
    _switchingEpisode = true;
    _nextEpisodePrefetch.cancelAndClear();
    try {
      await _persistProgress();
      if (_teardown.isDisposed || !mounted) return;
      final resolved = await resolver(routeIdx, epIdx);
      if (resolved == null || !mounted || _teardown.isDisposed) { _switchingEpisode = false; return; }
      _handingOffToReplacement = true;
      _stopAndSilenceSync();
      final nextQueue = buildPlayerRouteQueue(
        episodes: widget.routes[routeIdx].episodes, baseUid: resolved.$1.itemUid, currentIndex: epIdx,
      );
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: resolved.$1, httpHeaders: resolved.$2, queue: nextQueue, routes: widget.routes,
          initialRouteIndex: routeIdx, onResolveRouteEpisode: widget.onResolveRouteEpisode,
          onResolveQueueEpisode: (idx) => resolver(routeIdx, idx),
          onRequestTrickplayFrame: widget.onRequestTrickplayFrame,
          onPreviousChannel: widget.onPreviousChannel, onNextChannel: widget.onNextChannel,
          fullscreenController: _fullscreen,
        ),
      ));
    } catch (_) {
      _switchingEpisode = false;
    }
  }

  Future<void> _applyQualityPreset(PlayerQualityPreset preset) async {
    if (preset == _qualityPreset || _switchingQuality || _teardown.isDisposed) return;
    _switchingQuality = true;
    try {
      final shouldResume = resolveBackendSwitchAutoPlay(
        isPlaying: _playing, isBuffering: _bufferingVN.value,
        desiredPlaying: _isMedia3Active ? (_androidMedia3?.playWhenReady ?? _desiredPlaying) : _desiredPlaying,
      );
      final settings = await PlayerEngineSettings.resolveWithDiskCacheSettings(_core, ref.read(playerEngineSettingsProvider));
      final res = await executePlayerQualitySwitch(
        currentPreset: _qualityPreset, requestedPreset: preset, currentUri: _activeStreamUri,
        currentStreamInfo: _playbackStreamInfo, resumePosition: _positionVN.value, shouldResumePlayback: shouldResume,
        renegotiate: (uri, p) => renegotiatePlaybackQuality(core: _core, uri: uri, preset: p),
        openStream: ({required uri, required startPosition, required autoPlay}) =>
            _reopenActiveStreamForQuality(uri: uri, startPosition: startPosition, autoPlay: autoPlay, engineSettings: settings),
      );
      if (await _teardown.abortIfDisposed() || !mounted) return;
      if (res.succeeded) {
        _update(() { _qualityPreset = res.activePreset; _activeStreamUri = res.activeUri; _playbackStreamInfo = res.streamInfo; _desiredPlaying = shouldResume; });
        _showTransient(FiraTransientFeedback(icon: Icons.high_quality_rounded, label: res.activePreset.shortLabel, accentColor: FiraPalette.darkCinemaCyan));
      } else {
        final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
        _showTransient(FiraTransientFeedback(icon: Icons.error_outline_rounded, label: zh ? '画质切换失败，已保持原画质' : 'Quality switch failed', accentColor: FiraPalette.darkFlameGold));
      }
    } finally { _switchingQuality = false; }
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
    unawaited(AppDiagnosticLog.instance.warn('BlurayMenu', '${alert.kind.name}: ${alert.rawMessage}'));
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    _showTransient(FiraTransientFeedback(
      icon: Icons.album_rounded, label: alert.title(zh),
      subtitle: alert.detail(zh), accentColor: FiraPalette.darkFlameGold,
    ));
  }

  Future<void> _fallbackFromNativeDiscMenu(String fallbackUri) async {
    if (_teardown.isDisposed || !mounted) return;
    _update(() => _discMenuInteractive = false);
    _playbackErrorVN.value = null;
    try {
      await _player.open(
        Media(fallbackUri, httpHeaders: widget.httpHeaders),
        play: true,
      );
      if (!mounted || _teardown.isDisposed) return;
      final l10n = AppLocalizations.of(context);
      final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
      final reason = _lastBlurayAlert?.title(zh);
      _showTransient(FiraTransientFeedback(
        icon: Icons.album_rounded,
        label: reason ?? l10n.playerDiscFallbackTitle,
        subtitle: _lastBlurayAlert?.detail(zh) ?? l10n.playerDiscFallbackSubtitle,
        accentColor: FiraPalette.darkFlameGold,
      ));
    } catch (_) {}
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
      _discFallbackAttempted = false;
      _lastBlurayAlert = null;
      _videoWidth = null;
      _videoHeight = null;
      _playbackErrorVN.value = null;
      final bdSettings = ref.read(blurayMenuSettingsProvider);
      await BlurayRuntimeManager.instance.syncWithSettings(bdSettings);
      final menuCfg = disc.copyWith(
        interactiveMenu: true,
        regionCode: bdSettings.regionCode,
        bypassUoRestrictions: bdSettings.bypassUoRestrictions,
        keyFilePath: bdSettings.keyFilePath,
      );
      await MpvInteractiveDiscNav.configureOpticalDiscDevice(_player, menuCfg);
      if (mounted) {
        _osdVisibleVN.value = false;
        _update(() {
          _discMenuInteractive = true;
          _discMenuPinned = true;
        });
      }
      await _attachDiscMenuActiveObserver();
      await _player.open(Media(menuCfg.mpvUri), play: true);
    }
  }
}
