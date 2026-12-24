// 播放器底部抽屉/面板动作（音轨、字幕、弹幕、引擎设置、线路切换与画质切换），拆分自 video_player_page.dart。

part of 'video_player_page.dart';

extension _VideoPlayerSheets on _VideoPlayerPageState {
  void _openAudioTracksModal() => showPlayerAudioTracksModal(
    context, tracks: _tracks, activeTrack: _activeTrack,
    onSelect: (t) {
      unawaited(_player.setAudioTrack(t));
      _activeTrack = _activeTrack.copyWith(audio: t); _saveTrackPreferences();
    },
  );

  void _openSubtitleTracksModal() => showPlayerSubtitleTracksModal(
    context, tracks: _tracks, activeTrack: _activeTrack,
    externalSubtitles: widget.target.externalSubtitles, subtitleStyle: _subtitleStyle,
    onStyleChanged: (st) { _update(() => _subtitleStyle = st); unawaited(st.applyToPlayer(_player)); },
    onOpenSubtitleStyleSheet: _openSubtitleStyleSheet,
    onAiTranslateBilingual: () => unawaited(_openAiBilingualTranslateDialog()),
    onSelect: (t) {
      unawaited(_player.setSubtitleTrack(t));
      _activeTrack = _activeTrack.copyWith(subtitle: t); _saveTrackPreferences();
    },
  );

  void _openModalWithOsdHold(Future<void> modal) { _hideTimer?.cancel(); modal.whenComplete(_scheduleHideOsd); }

  void _openBlurayMenuSheet() => _openModalWithOsdHold(showBlurayMenuModal(
    context, player: _player, fallbackTitle: widget.target.title,
    uri: widget.target.uri, discMenu: widget.blurayMenu,
    onSelectPlaylist: widget.onResolveBlurayPlaylist == null
        ? null
        : (pl) => unawaited(_switchBlurayPlaylist(pl)),
    onSeekChapter: (pos) => unawaited(_player.seek(pos)),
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
    onShaderPresetChanged: (preset) { _update(() => _shaderPreset = preset); unawaited(_applyShaderPreset()); },
    onShaderOnlySub4kChanged: (v) { _update(() => _shaderOnlySub4k = v); unawaited(_applyShaderPreset()); },
    onImportCustomShader: (p) => unawaited(_applyShaderPreset(customPath: p)),
    onEngineApplied: () { if (_showStatsHud) unawaited(_refreshTelemetry()); },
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
      _stopAndSilenceSync();
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: nextTarget,
          blurayMenu: nextMenu,
          onResolveBlurayPlaylist: widget.onResolveBlurayPlaylist,
          httpHeaders: widget.httpHeaders,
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
