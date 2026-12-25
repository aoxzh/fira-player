// 播放器底部抽屉/面板动作（音轨、字幕、弹幕、引擎设置、线路切换与画质切换），拆分自 video_player_page.dart。

part of 'video_player_page.dart';

extension _VideoPlayerSheets on _VideoPlayerPageState {
  void _openAudioTracksModal() => _openModalWithOsdHold(showPlayerAudioTracksModal(
    context, tracks: _tracks, activeTrack: _activeTrack,
    onSelect: (t) {
      _activeTrack = _activeTrack.copyWith(audio: t); _saveTrackPreferences();
      unawaited(
        _player.setAudioTrack(t).then(
          (_) => Future<void>.delayed(
            const Duration(milliseconds: 250),
            _refreshStartupFormatBadges,
          ),
        ),
      );
    },
  ));

  void _openSubtitleTracksModal() => _openModalWithOsdHold(showPlayerSubtitleTracksModal(
    context, tracks: _tracks, activeTrack: _activeTrack,
    externalSubtitles: widget.target.externalSubtitles, subtitleStyle: _subtitleStyle,
    onStyleChanged: (st) { _update(() => _subtitleStyle = st); unawaited(st.applyToPlayer(_player)); },
    onOpenSubtitleStyleSheet: _openSubtitleStyleSheet,
    onSearchOnlineSubtitles: _openOnlineSubtitleSheet,
    onAiTranslateBilingual: () => unawaited(_openAiBilingualTranslateDialog()),
    onSelect: (t) {
      unawaited(_player.setSubtitleTrack(t));
      _activeTrack = _activeTrack.copyWith(subtitle: t); _saveTrackPreferences();
    },
  ));

  void _openOnlineSubtitleSheet() => _openModalWithOsdHold(showPlayerOnlineSubtitleSheet(
    context,
    core: _core,
    itemId: widget.target.itemId,
    initialTitle: widget.target.title,
    onSubtitleReady: (track) {
      unawaited(_player.setSubtitleTrack(track));
      _activeTrack = _activeTrack.copyWith(subtitle: track);
      _saveTrackPreferences();
      if (mounted) {
        final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
        _showTransient(FiraTransientFeedback(
          icon: Icons.subtitles_rounded,
          label: zh ? '在线字幕已挂载' : 'Online Subtitle Loaded',
          subtitle: track.title,
          accentColor: FiraPalette.darkCinemaCyan,
        ));
      }
    },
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
    if (!_androidPip.isAndroid) return;
    unawaited(_androidPip.initialize().then((supported) {
      if (mounted && !_teardown.isDisposed && supported != _androidPipSupported) {
        _update(() => _androidPipSupported = supported);
      }
      if (supported) _syncAndroidAutoPip();
    }));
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
    ));
  }

  Future<void> _enterAndroidPip() async {
    if (!_androidPipSupported || _teardown.isDisposed) return;
    _osdVisibleVN.value = false;
    await _androidPip.enterPip(
      aspectWidth: _videoWidth,
      aspectHeight: _videoHeight,
    );
  }

  void _maybeTriggerScrobble(Duration pos) {
    final durMs = _durationVN.value.inMilliseconds > 0
        ? _durationVN.value.inMilliseconds
        : widget.target.durationMs;
    if (durMs <= 0 || widget.target.itemId <= 0) return;
    final dur = Duration(milliseconds: durMs);
    if (!_scrobbleGuard.shouldTrigger(
      itemId: widget.target.itemId,
      position: pos,
      duration: dur,
    )) {
      return;
    }
    unawaited(_scrobbleGuard.maybeScrobble(
      core: _core,
      itemId: widget.target.itemId,
      position: pos,
      duration: dur,
    ));
  }

  void _openModalWithOsdHold(Future<void> modal) { _hideTimer?.cancel(); modal.whenComplete(_scheduleHideOsd); }

  void _openBlurayMenuSheet() => _openModalWithOsdHold(showBlurayMenuModal(
    context, player: _player, fallbackTitle: widget.target.title,
    uri: widget.target.uri, discMenu: widget.blurayMenu,
    onSelectPlaylist: widget.onResolveBlurayPlaylist == null
        ? null
        : (pl) => unawaited(_switchBlurayPlaylist(pl)),
    onSeekChapter: (pos) => unawaited(_player.seek(pos)),
    onOpenInteractiveDiscMenu: (widget.opticalDisc != null ||
            widget.target.uri.toLowerCase().startsWith('bd://') ||
            widget.target.uri.toLowerCase().startsWith('dvd://'))
        ? () => unawaited(_openOrToggleInteractiveDiscMenu(popup: false))
        : null,
  ));

  void _openRoutesSheet() => _openModalWithOsdHold(showPlayerRoutesAndEpisodesSheet(
    context, routes: widget.routes, activeRouteIndex: widget.initialRouteIndex,
    activeEpisodeIndex: widget.queue?.currentIndex ?? 0,
    onSelectEpisode: (r, e) => unawaited(_switchRouteEpisode(r, e)),
  ));

  void _openQualitySheet() => _openModalWithOsdHold(showPlayerQualitySheet(
    context, current: _qualityPreset, onSelected: (p) => unawaited(_applyQualityPreset(p)),
  ));

  void _openDanmakuSheet() => _openModalWithOsdHold(showPlayerDanmakuModal(
    context, title: widget.target.title, loadedCount: _danmakuItems.length, config: _danmakuConfig,
    core: _core, itemId: widget.target.itemId,
    onConfigChanged: (cfg) => _update(() => _danmakuConfig = cfg),
    onItemsLoaded: (items) => _update(() {
      _danmakuItems = items; _danmakuConfig = _danmakuConfig.copyWith(enabled: true);
    }),
  ));

  void _openSubtitleStyleSheet() => _openModalWithOsdHold(showSubtitleStyleSheet(
    context, player: _player, onConfigChanged: (cfg) { if (mounted) _update(() => _subDelaySec = cfg.timeOffsetSec); },
  ));

  void _openEngineSettingsSheet() => _openModalWithOsdHold(showPlayerEngineSettingsModal(
    context, player: _player,
    getVideoFit: () => _videoFit, getAudioDelaySec: () => _audioDelaySec,
    getSubDelaySec: () => _subDelaySec, getShaderPreset: () => _shaderPreset,
    getShaderOnlySub4k: () => _shaderOnlySub4k,
    onVideoFitChanged: (fit) => _update(() => _videoFit = fit),
    onAudioDelayChanged: (sec) {
      _update(() => _audioDelaySec = sec);
      unawaited(MpvEngineConfigurator.setDelays(_player, audioDelaySec: sec)); _saveTrackPreferences();
    },
    onSubDelayChanged: (sec) {
      _update(() => _subDelaySec = sec);
      unawaited(MpvEngineConfigurator.setDelays(_player, subDelaySec: sec)); _saveTrackPreferences();
    },
    onShaderPresetChanged: (preset) {
      _customShaderPath = null;
      _update(() => _shaderPreset = preset);
      unawaited(_applyShaderPreset());
    },
    onShaderOnlySub4kChanged: (v) {
      _update(() => _shaderOnlySub4k = v);
      unawaited(_applyShaderPreset(customPath: _customShaderPath));
    },
    onImportCustomShader: (p) {
      _customShaderPath = p;
      unawaited(_applyShaderPreset(customPath: p));
    },
    onEngineApplied: () {
      if (_shaderPreset != FiraShaderPreset.off || (_customShaderPath?.isNotEmpty ?? false)) {
        unawaited(_applyShaderPreset(customPath: _customShaderPath));
      }
      if (_audioEnhance.hasFilters || _audioEnhance.clampedGain > 100.5) {
        unawaited(MpvProControls.applyAudioEnhance(
          _player,
          _audioEnhance,
          includeLoudnorm: ref.read(playerEngineSettingsProvider).audioLoudnorm,
        ));
      }
      unawaited(_refreshLiveTelemetryOnce());
    },
    onOpenSubtitleStyle: _openSubtitleStyleSheet,
    onStepFrame: (fwd) => unawaited(MpvEngineConfigurator.stepFrame(_player, forward: fwd)),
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
          target: resolved.$1, httpHeaders: resolved.$2, queue: nextQueue,
          routes: widget.routes, initialRouteIndex: routeIdx,
          onResolveRouteEpisode: widget.onResolveRouteEpisode,
          onResolveQueueEpisode: (idx) => resolver(routeIdx, idx),
          onRequestTrickplayFrame: widget.onRequestTrickplayFrame,
          onPreviousChannel: widget.onPreviousChannel,
          onNextChannel: widget.onNextChannel,
          fullscreenController: _fullscreen,
        ),
      ));
    } catch (_) {
      _switchingEpisode = false;
    }
  }

  Future<void> _applyQualityPreset(PlayerQualityPreset preset) async {
    if (preset == _qualityPreset || _teardown.isDisposed) return;
    final resumePos = _positionVN.value;
    _update(() => _qualityPreset = preset);
    await _player.open(
      Media(preset.buildStreamUri(widget.target.uri), httpHeaders: widget.httpHeaders, start: resumePos),
      play: _playing,
    );
    if (await _teardown.abortIfDisposed()) return;
    if (mounted) {
      _showTransient(FiraTransientFeedback(
        icon: Icons.high_quality_rounded, label: preset.shortLabel, accentColor: FiraPalette.darkCinemaCyan,
      ));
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

  void _onDiscMenuActiveChanged(bool active) {
    if (_teardown.isDisposed || !mounted) return;
    final wasInteractive = _discMenuInteractive;
    if (active) {
      // Entering Top Menu or Popup Menu: hide standard playback seekbar OSD so
      // the native HDMV/BD-J animated menu renders completely unobstructed.
      _osdVisibleVN.value = false;
      if (!wasInteractive) _update(() => _discMenuInteractive = true);
    } else if (wasInteractive) {
      // Leaving the disc menu (e.g. user clicked "Play Movie"): restore normal
      // player controls, refresh native Blu-ray chapters & HDR/Atmos format badges.
      _update(() => _discMenuInteractive = false);
      unawaited(_loadChaptersDelayed());
      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 500),
          _refreshStartupFormatBadges,
        ),
      );
    }
  }

  void _handlePlayerLogForBluray(PlayerLog log) {
    if (_teardown.isDisposed || !mounted) return;
    final alert = classifyMpvBlurayLog(log.prefix, log.text);
    if (alert == null) return;
    if (_lastBlurayAlert?.kind == alert.kind) return;
    _lastBlurayAlert = alert;
    unawaited(
      AppDiagnosticLog.instance.warn(
        'BlurayMenu',
        '${alert.kind.name}: ${alert.rawMessage}',
      ),
    );
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    _showTransient(
      FiraTransientFeedback(
        icon: Icons.album_rounded,
        label: alert.title(zh),
        subtitle: alert.detail(zh),
        accentColor: FiraPalette.darkFlameGold,
      ),
    );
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
      final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
      final reason = _lastBlurayAlert?.title(zh);
      _showTransient(FiraTransientFeedback(
        icon: Icons.album_rounded,
        label: reason ??
            (zh ? '原盘交互菜单启动失败，已回退正片播放' : 'Disc menu unavailable — playing main title'),
        subtitle: _lastBlurayAlert?.detail(zh) ??
            (zh
                ? '可在设置检查蓝光菜单环境，或点右上角光盘图标切换标题与章节'
                : 'Check Blu-ray runtime in Settings or use disc icon for titles & chapters'),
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
      if (!_discMenuInteractive && mounted) {
        _osdVisibleVN.value = false;
        _update(() => _discMenuInteractive = true);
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
        _update(() => _discMenuInteractive = true);
      }
      await _attachDiscMenuActiveObserver();
      await _player.open(Media(menuCfg.mpvUri), play: true);
    }
  }

  Future<void> _refreshLiveTelemetryOnce() async {
    if (_teardown.isDisposed || !mounted) return;
    final snapshot = await MpvEngineConfigurator.queryTelemetry(_player);
    if (_teardown.isDisposed || !mounted) return;
    _telemetryVN.value = snapshot;
  }

  /// YaoPlayer (`mpv-Yaozhi`) startup & track-switch format badge refresher.
  Future<void> _refreshStartupFormatBadges() async {
    if (_teardown.isDisposed || !mounted) return;
    final snapshot = await MpvEngineConfigurator.queryTelemetry(_player);
    if (_teardown.isDisposed || !mounted) return;
    _telemetryVN.value = snapshot;
    final badges = detectPlayerMediaFormatBadges(
      telemetry: snapshot,
      videoParams: _videoParams,
      activeTrack: _activeTrack,
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
    );
    if (badges.isEmpty) return;
    _startupBadgesVN.value = badges;
    _startupBadgesVisibleVN.value = true;
    _badgeHideTimer?.cancel();
    _badgeHideTimer = Timer(const Duration(milliseconds: 3600), () {
      if (mounted && !_teardown.isDisposed) {
        _startupBadgesVisibleVN.value = false;
      }
    });
  }

  /// YaoPlayer shortcut (`Backspace`): reset playback speed back to 1.0x.
  void _resetPlaybackSpeed() {
    _update(() => _speed = 1.0);
    unawaited(_player.setRate(1.0));
    _showTransient(buildSpeedFeedback(1.0));
  }

  /// YaoPlayer shortcut (`Z` / `X`): fine-tune subtitle sync offset by delta seconds.
  void _adjustSubDelayBy(double deltaSec) {
    final next = ((_subDelaySec + deltaSec) * 100).round() / 100.0;
    _update(() => _subDelaySec = next);
    unawaited(MpvEngineConfigurator.setDelays(_player, subDelaySec: next));
    _saveTrackPreferences();
    final ms = (next * 1000).round();
    _showTransient(FiraTransientFeedback(
      icon: Icons.subtitles_rounded,
      label: 'Sub ${ms >= 0 ? '+' : ''}${ms}ms',
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }

  /// YaoPlayer shortcut (`A`): cycle audio track cleanly & refresh format badges.
  void _cycleAudioTrack() {
    final list = _tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    if (list.isEmpty) return;
    final curIdx = list.indexWhere((t) => t.id == _activeTrack.audio.id);
    final next = list[(curIdx + 1) % list.length];
    _activeTrack = _activeTrack.copyWith(audio: next);
    _saveTrackPreferences();
    unawaited(
      _player.setAudioTrack(next).then(
        (_) => Future<void>.delayed(
          const Duration(milliseconds: 250),
          _refreshStartupFormatBadges,
        ),
      ),
    );
    _showTransient(FiraTransientFeedback(
      icon: Icons.audiotrack_rounded,
      label: next.title ?? next.language ?? 'Audio #${next.id}',
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }

  /// YaoPlayer shortcut (`J`): cycle subtitle track (including off).
  void _cycleSubtitleTrack() {
    final list = <SubtitleTrack>[
      ..._tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no'),
      SubtitleTrack.no(),
    ];
    if (list.isEmpty) return;
    final curIdx = list.indexWhere((t) => t.id == _activeTrack.subtitle.id);
    final next = list[(curIdx + 1) % list.length];
    unawaited(_player.setSubtitleTrack(next));
    _activeTrack = _activeTrack.copyWith(subtitle: next);
    _saveTrackPreferences();
    _showTransient(FiraTransientFeedback(
      icon: Icons.subtitles_rounded,
      label: next.id == 'no' ? 'Sub Off' : (next.title ?? next.language ?? 'Sub #${next.id}'),
      accentColor: FiraPalette.darkFlameGold,
    ));
  }

  /// YaoPlayer shortcut (`Ctrl+0/1/2/3`): quick GLSL shader slot switcher.
  void _applyQuickShaderSlot(int slot) {
    final target = switch (slot) {
      1 => FiraShaderPreset.anime4kFast,
      2 => FiraShaderPreset.anime4kBalanced,
      3 => FiraShaderPreset.cinemaSharpen,
      _ => FiraShaderPreset.off,
    };
    final next = (slot > 0 && _shaderPreset == target) ? FiraShaderPreset.off : target;
    _update(() => _shaderPreset = next);
    unawaited(_applyShaderPreset());
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    _showTransient(FiraTransientFeedback(
      icon: Icons.auto_awesome_rounded,
      label: shaderPresetLabel(next, zh),
      accentColor: FiraPalette.darkFlameGold,
    ));
  }
}

/// 播放失败浮层：libmpv / media_kit 错误事件不再静默黑屏，而是清晰提示原因并提供关闭/退出操作。
class _PlaybackErrorBanner extends StatelessWidget {
  const _PlaybackErrorBanner({
    required this.errorListenable,
    required this.topPad,
    required this.onDismiss,
    required this.onExit,
  });

  final ValueListenable<String?> errorListenable;
  final double topPad;
  final VoidCallback onDismiss;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return ValueListenableBuilder<String?>(
      valueListenable: errorListenable,
      builder: (_, error, _) {
        if (error == null) return const SizedBox.shrink();
        return Positioned(
          left: FiraSpacing.lg,
          right: FiraSpacing.lg,
          top: topPad + 72,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Material(
                key: const Key('player_error_banner'),
                color: FiraPalette.darkSurfaceElevated.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(FiraRadius.md),
                child: Padding(
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, color: FiraPalette.darkAccent),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: Text(
                          '${zh ? '播放出错' : 'Playback error'}: $error',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                        ),
                      ),
                      TextButton(onPressed: onExit, child: Text(zh ? '退出' : 'Exit')),
                      IconButton(
                        onPressed: onDismiss,
                        icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
