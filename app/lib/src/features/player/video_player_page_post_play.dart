// Standalone movie post-play recommendation summary wiring extracted from
// `video_player_page.dart` to keep single-file line counts strictly <= 995.

part of 'video_player_page.dart';

extension _VideoPlayerPostPlay on _VideoPlayerPageState {
  Widget _buildMoviePostPlayOverlay() {
    return _MoviePostPlayHost(
      target: widget.target,
      core: _core,
      positionListenable: _positionVN,
      durationListenable: _durationVN,
      playbackEndedListenable: _playbackEndedVN,
      isInPipModeListenable: _androidPip.isInPipMode,
      desktopPipActiveListenable: _desktopPlatform.isPipActiveVN,
      hasNextInQueue: _queue?.nextIndex != null,
      hasChannelSwitchCallbacks:
          widget.onPreviousChannel != null || widget.onNextChannel != null,
      skipSegments: _skipSegments,
      chapters: _chapters,
      isDiscMenuActive: _discMenuInteractive,
      isLocked: _locked,
      isSensitive: _isSensitivePlayback,
      onReplay: () => unawaited(_replayFromEndScreen()),
      onExit: () => unawaited(_exitPlayer()),
      onDismissCompleted: () {
        if (mounted && _playbackEndedVN.value) {
          _osdVisibleVN.value = true;
        }
      },
      onSelectSimilar: (item) => unawaited(_playSimilarMovieFromPostPlay(item)),
    );
  }

  Future<void> _playSimilarMovieFromPostPlay(FiraMediaItem item) async {
    if (item.id <= 0 || _switchingEpisode || _teardown.isDisposed) return;
    final gen = _sessionController.beginEpisodeSwitch(
      reason: 'post_play_similar_${item.id}',
    );
    try {
      final nextTarget = await _core.resolvePlayback(
        item.id,
        profileId: _effectiveProfileId,
      );
      if (nextTarget == null ||
          !mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        _sessionController.finishEpisodeSwitch(gen);
        return;
      }
      await _persistProgress();
      if (!mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        _sessionController.finishEpisodeSwitch(gen);
        return;
      }
      await _prepareWindowsHdrBeforeTargetReplacement(nextTarget: nextTarget);
      if (!mounted ||
          _teardown.isDisposed ||
          !_sessionController.isCurrentGeneration(gen)) {
        _sessionController.finishEpisodeSwitch(gen);
        return;
      }
      _sessionController.markHandingOffToReplacement();
      _stopAndSilenceSync();
      final nextArtwork = (item.backdropPath?.trim().isNotEmpty ?? false)
          ? item.backdropPath!.trim()
          : item.posterPath?.trim();
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: nextTarget,
            artworkUrl: nextArtwork,
            fullscreenController: _fullscreen,
            alwaysOnTopController: _v042.alwaysOnTop,
            androidPipController: _androidPip,
          ),
        ),
      );
    } catch (e) {
      unawaited(
        AppDiagnosticLog.instance.error(
          'Player',
          'Post-play similar movie switch failed',
          e,
        ),
      );
      _sessionController.finishEpisodeSwitch(gen);
    }
  }
}

class _MoviePostPlayHost extends StatefulWidget {
  const _MoviePostPlayHost({
    required this.target,
    required this.core,
    required this.positionListenable,
    required this.durationListenable,
    required this.playbackEndedListenable,
    required this.isInPipModeListenable,
    required this.desktopPipActiveListenable,
    required this.hasNextInQueue,
    required this.hasChannelSwitchCallbacks,
    required this.skipSegments,
    required this.chapters,
    required this.isDiscMenuActive,
    required this.isLocked,
    required this.isSensitive,
    required this.onReplay,
    required this.onExit,
    required this.onDismissCompleted,
    required this.onSelectSimilar,
  });

  final FiraPlaybackTarget target;
  final FiraCoreService core;
  final ValueListenable<Duration> positionListenable;
  final ValueListenable<Duration> durationListenable;
  final ValueListenable<bool> playbackEndedListenable;
  final ValueListenable<bool> isInPipModeListenable;
  final ValueListenable<bool> desktopPipActiveListenable;
  final bool hasNextInQueue;
  final bool hasChannelSwitchCallbacks;
  final List<FiraSkipSegment> skipSegments;
  final List<FiraPlayerChapter> chapters;
  final bool isDiscMenuActive;
  final bool isLocked;
  final bool isSensitive;
  final VoidCallback onReplay;
  final VoidCallback onExit;
  final VoidCallback onDismissCompleted;
  final ValueChanged<FiraMediaItem> onSelectSimilar;

  @override
  State<_MoviePostPlayHost> createState() => _MoviePostPlayHostState();
}

class _MoviePostPlayHostState extends State<_MoviePostPlayHost> {
  late Listenable _combined;
  bool _dismissedPreEnd = false;
  bool _dismissedCompleted = false;
  bool _hydratedItemState = false;
  bool _hydrating = false;
  bool _initialFavorite = false;
  bool _initialWatched = false;

  void _rebuildCombinedListenable() {
    _combined = Listenable.merge([
      widget.positionListenable,
      widget.durationListenable,
      widget.playbackEndedListenable,
      widget.isInPipModeListenable,
      widget.desktopPipActiveListenable,
    ]);
  }

  @override
  void initState() {
    super.initState();
    _rebuildCombinedListenable();
  }

  @override
  void didUpdateWidget(covariant _MoviePostPlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionListenable != widget.positionListenable ||
        oldWidget.durationListenable != widget.durationListenable ||
        oldWidget.playbackEndedListenable != widget.playbackEndedListenable ||
        oldWidget.isInPipModeListenable != widget.isInPipModeListenable ||
        oldWidget.desktopPipActiveListenable !=
            widget.desktopPipActiveListenable) {
      _rebuildCombinedListenable();
    }
    if (oldWidget.target.itemId != widget.target.itemId ||
        oldWidget.target.itemUid != widget.target.itemUid) {
      _dismissedPreEnd = false;
      _dismissedCompleted = false;
      _hydratedItemState = false;
      _hydrating = false;
      _initialFavorite = false;
      _initialWatched = false;
    }
  }

  bool get _canMutateLibraryItem =>
      !widget.isSensitive &&
      widget.target.itemId > 0 &&
      !isIsolatedNsfwItemUid(widget.target.itemUid);

  void _bumpLibraryRefresh() {
    try {
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(libraryRefreshTickProvider.notifier).bump();
    } catch (_) {}
  }

  void _ensureItemStateHydrated() {
    if (!_canMutateLibraryItem || _hydratedItemState || _hydrating) return;
    _hydrating = true;
    final targetItemId = widget.target.itemId;
    unawaited(
      widget.core
          .getMediaDetail(targetItemId)
          .then((detail) {
            if (!mounted || widget.target.itemId != targetItemId) return;
            setState(() {
              _hydratedItemState = true;
              _hydrating = false;
              if (detail != null) {
                _initialFavorite = detail.summary.isFavorite;
                _initialWatched = detail.summary.isWatched;
              }
            });
          })
          .catchError((_) {
            if (!mounted || widget.target.itemId != targetItemId) return;
            _hydrating = false;
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _combined,
      builder: (_, _) {
        final pos = widget.positionListenable.value;
        final dur = widget.durationListenable.value > Duration.zero
            ? widget.durationListenable.value
            : Duration(milliseconds: widget.target.durationMs);
        final ended = widget.playbackEndedListenable.value;
        final inPip =
            widget.isInPipModeListenable.value ||
            widget.desktopPipActiveListenable.value;
        final isLive = isLiveIptvPlaybackTarget(
          target: widget.target,
          hasChannelSwitchCallbacks: widget.hasChannelSwitchCallbacks,
          duration: dur,
        );

        final decision = resolveMoviePostPlayHostDecision(
          hasNextInQueue: widget.hasNextInQueue,
          playbackEnded: ended,
          position: pos,
          duration: dur,
          dismissedPreEnd: _dismissedPreEnd,
          dismissedCompleted: _dismissedCompleted,
          skipSegments: widget.skipSegments,
          chapters: widget.chapters,
          isDiscMenuActive: widget.isDiscMenuActive,
          isInPipMode: inPip,
          isLocked: widget.isLocked,
          isLiveIptv: isLive,
        );
        _dismissedPreEnd = decision.dismissedPreEnd;
        _dismissedCompleted = decision.dismissedCompleted;

        if (decision.showFallbackEndOverlay) {
          return PlayerEndOverlay(
            visibleListenable: widget.playbackEndedListenable,
            title: widget.target.title,
            onReplay: widget.onReplay,
            onExit: widget.onExit,
          );
        }

        if (!decision.showPostPlay) return const SizedBox.shrink();
        _ensureItemStateHydrated();

        return MoviePostPlayOverlay(
          title: widget.target.title,
          reason: decision.reason,
          itemId: widget.target.itemId,
          itemUid: widget.target.itemUid,
          isSensitive: widget.isSensitive,
          initialFavorite: _initialFavorite,
          initialWatched: _initialWatched,
          onToggleFavorite: _canMutateLibraryItem
              ? (next) async {
                  final itemId = widget.target.itemId;
                  await widget.core.setFavorite(itemId, next);
                  if (mounted && widget.target.itemId == itemId) {
                    _initialFavorite = next;
                    _bumpLibraryRefresh();
                  }
                }
              : null,
          onToggleWatched: _canMutateLibraryItem
              ? (next) async {
                  final itemId = widget.target.itemId;
                  await widget.core.setItemWatched(itemId, watched: next);
                  if (mounted && widget.target.itemId == itemId) {
                    _initialWatched = next;
                    _bumpLibraryRefresh();
                  }
                }
              : null,
          onSelectSimilar: widget.onSelectSimilar,
          onReplay: () {
            if (mounted) {
              setState(() {
                _dismissedPreEnd = false;
                _dismissedCompleted = false;
              });
            }
            widget.onReplay();
          },
          onDismiss: () {
            if (mounted) {
              setState(() {
                if (ended) {
                  _dismissedCompleted = true;
                } else {
                  _dismissedPreEnd = true;
                }
              });
            }
            if (ended) widget.onDismissCompleted();
          },
          onExit: widget.onExit,
        );
      },
    );
  }
}
