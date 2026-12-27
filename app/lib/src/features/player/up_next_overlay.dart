// Infuse 8 style floating "Up Next / 即将播放下一集" episode countdown overlay.
//
// Displays a bottom-right cinema glassmorphic card during the final 30 seconds
// of playback, upon entering an Outro/ED chapter, or during post-completion
// auto-next countdown. Respects PiP, Blu-ray/DVD interactive disc menu, screen
// lock, per-episode dismissal, reduced motion (`MediaQuery.disableAnimationsOf`),
// and cancels countdown timers cleanly on pause, seek-back, or dispose.
//
// All colors strictly originate from `tokens.dart` (zero hardcoded hex colors).

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import 'player_engine.dart';
import 'player_features.dart';

/// Default final playback window during which the Up Next overlay appears.
const Duration kUpNextDefaultTriggerWindow = Duration(seconds: 30);

/// Default auto-advance countdown duration when triggered via an Outro chapter.
const int kUpNextDefaultOutroCountdownSeconds = 15;

/// Why the Up Next overlay is currently triggered (or hidden).
enum UpNextTriggerReason {
  none,
  finalWindow,
  outroSegment,
  postCompletion,
}

/// Snapshot of Up Next visibility, reason, remaining time, and progress.
@immutable
class UpNextTriggerState {
  const UpNextTriggerState({
    required this.shouldShow,
    required this.reason,
    required this.remaining,
    required this.countdownSeconds,
    required this.progress,
  });

  static const UpNextTriggerState hidden = UpNextTriggerState(
    shouldShow: false,
    reason: UpNextTriggerReason.none,
    remaining: Duration.zero,
    countdownSeconds: 0,
    progress: 0.0,
  );

  final bool shouldShow;
  final UpNextTriggerReason reason;
  final Duration remaining;
  final int countdownSeconds;
  final double progress;
}

/// Formats `SxxExx · Next Episode Title` cleanly from next episode metadata.
String formatUpNextEpisodeLabel(FiraMediaItem item) {
  final rawTitle = item.title.trim();
  final season = item.seasonNo;
  final episode = item.episodeNo;

  String? code;
  if (season != null && season > 0 && episode != null && episode > 0) {
    final s = season.toString().padLeft(2, '0');
    final e = episode.toString().padLeft(2, '0');
    code = 'S${s}E$e';
  } else if (episode != null && episode > 0) {
    final e = episode.toString().padLeft(2, '0');
    code = 'E$e';
  }

  if (code == null) return rawTitle;
  if (rawTitle.isEmpty) return code;
  if (rawTitle.toUpperCase().startsWith(code)) return rawTitle;
  return '$code · $rawTitle';
}

/// Pure trigger evaluation for the Up Next overlay (unit-testable).
///
/// Never triggers when:
/// - `nextItem == null`
/// - `dismissed == true`
/// - `isInPipMode == true`
/// - `isDiscMenuActive == true`
/// - `isLocked == true`
UpNextTriggerState evaluateUpNextTrigger({
  required FiraMediaItem? nextItem,
  required Duration position,
  required Duration duration,
  List<FiraSkipSegment> skipSegments = const [],
  List<FiraPlayerChapter> chapters = const [],
  int? externalSecondsLeft,
  int externalTotalSeconds = 8,
  Duration triggerWindow = kUpNextDefaultTriggerWindow,
  bool dismissed = false,
  bool isInPipMode = false,
  bool isDiscMenuActive = false,
  bool isLocked = false,
}) {
  if (nextItem == null ||
      dismissed ||
      isInPipMode ||
      isDiscMenuActive ||
      isLocked) {
    return UpNextTriggerState.hidden;
  }

  // 1. Post-completion countdown (e.g. player stream completed).
  if (externalSecondsLeft != null) {
    final total = externalTotalSeconds > 0 ? externalTotalSeconds : 8;
    final clamped = externalSecondsLeft.clamp(0, total);
    return UpNextTriggerState(
      shouldShow: true,
      reason: UpNextTriggerReason.postCompletion,
      remaining: Duration(seconds: clamped),
      countdownSeconds: clamped,
      progress: (clamped / total).clamp(0.0, 1.0),
    );
  }

  // 2. Entering an Outro / ED skip segment or detected Outro chapter.
  FiraSkipSegment? activeOutro = skipSegments
      .where((s) => s.kind == FiraSkipSegmentKind.outro && s.contains(position))
      .firstOrNull;
  if (activeOutro == null && chapters.isNotEmpty) {
    final detected = detectChapterSkipSegments(chapters, duration);
    activeOutro = detected
        .where(
          (s) => s.kind == FiraSkipSegmentKind.outro && s.contains(position),
        )
        .firstOrNull;
  }
  if (activeOutro != null) {
    final endTarget = duration > position ? duration : activeOutro.end;
    final rem = endTarget > position ? endTarget - position : Duration.zero;
    final spanMs = (activeOutro.end - activeOutro.start).inMilliseconds
        .clamp(1, 1 << 30);
    final remInSegMs = (activeOutro.end - position).inMilliseconds
        .clamp(0, spanMs);
    final sec = rem.inSeconds > 0
        ? (rem.inMilliseconds / 1000.0).ceil()
        : (remInSegMs / 1000.0).ceil();
    return UpNextTriggerState(
      shouldShow: true,
      reason: UpNextTriggerReason.outroSegment,
      remaining: rem,
      countdownSeconds: sec.clamp(0, 600),
      progress: (remInSegMs / spanMs).clamp(0.0, 1.0),
    );
  }

  // 3. Final 30 seconds of the current episode.
  if (duration > triggerWindow && position > Duration.zero) {
    final remaining = duration - position;
    if (!remaining.isNegative && remaining <= triggerWindow) {
      final windowMs = triggerWindow.inMilliseconds.clamp(1, 1 << 30);
      final sec = (remaining.inMilliseconds / 1000.0).ceil().clamp(
        0,
        triggerWindow.inSeconds,
      );
      return UpNextTriggerState(
        shouldShow: true,
        reason: UpNextTriggerReason.finalWindow,
        remaining: remaining,
        countdownSeconds: sec,
        progress: (remaining.inMilliseconds / windowMs).clamp(0.0, 1.0),
      );
    }
  }

  return UpNextTriggerState.hidden;
}

/// Deduplicated speculative next-episode playback target pre-resolver.
///
/// Resolves a queued next episode at most once per `(nextIndex, nextMediaId)`
/// when playback enters the final 30s/outro window, ignores stale completions
/// after cancel/switch/dispose, and lets `_playQueuedEpisode` reuse either an
/// already-resolved or still-in-flight target immediately.
class NextEpisodePrefetchCoordinator {
  int? _activeMediaId;
  int? _activeIndex;
  int _generation = 0;
  Future<(FiraPlaybackTarget, Map<String, String>?)?>? _inFlight;
  (FiraPlaybackTarget, Map<String, String>?)? _resolved;

  int? get prefetchedMediaId => _activeMediaId;
  int? get prefetchedIndex => _activeIndex;
  bool get hasResolvedTarget => _resolved != null;
  bool get isPrefetching => _inFlight != null && _resolved == null;

  /// Starts a background resolve once per `(nextIndex, nextMediaId)`.
  void triggerIfNeeded({
    required int nextIndex,
    required int nextMediaId,
    required Future<(FiraPlaybackTarget, Map<String, String>?)?> Function()
    resolver,
  }) {
    if (_activeMediaId == nextMediaId && _activeIndex == nextIndex) return;
    cancelAndClear();
    final gen = _generation;
    _activeMediaId = nextMediaId;
    _activeIndex = nextIndex;
    final future = () async {
      try {
        final result = await resolver();
        if (_generation != gen) return null;
        if (result == null) {
          _activeMediaId = null;
          _activeIndex = null;
          _inFlight = null;
          return null;
        }
        _resolved = result;
        return result;
      } catch (_) {
        if (_generation == gen) {
          _activeMediaId = null;
          _activeIndex = null;
          _inFlight = null;
        }
        return null;
      }
    }();
    _inFlight = future;
    unawaited(future);
  }

  /// Consumes a matching pre-resolved (or in-flight) target for
  /// `(nextIndex, nextMediaId)` and clears the cache afterwards.
  Future<(FiraPlaybackTarget, Map<String, String>?)?> takeFor({
    required int nextIndex,
    required int nextMediaId,
  }) async {
    if (_activeMediaId != nextMediaId || _activeIndex != nextIndex) {
      cancelAndClear();
      return null;
    }
    final ready = _resolved;
    if (ready != null) {
      cancelAndClear();
      return ready;
    }
    final pending = _inFlight;
    if (pending == null) {
      cancelAndClear();
      return null;
    }
    final result = await pending;
    cancelAndClear();
    return result;
  }

  /// Cancels any in-flight speculative resolve (ignoring its result) and drops
  /// any cached target. Safe to invoke on episode switch or dispose.
  void cancelAndClear() {
    _generation++;
    _activeMediaId = null;
    _activeIndex = null;
    _inFlight = null;
    _resolved = null;
  }
}

/// Discrete render-state key used by [UpNextOverlay] to gate rebuilds so
/// hidden playback triggers 0 rebuilds/s and visible playback updates at most
/// once per whole-second countdown or pause/visibility transition.
@immutable
class _UpNextDiscreteState {
  const _UpNextDiscreteState({
    required this.shouldShow,
    required this.reason,
    required this.displaySeconds,
    required this.isPaused,
  });

  static const _UpNextDiscreteState hidden = _UpNextDiscreteState(
    shouldShow: false,
    reason: UpNextTriggerReason.none,
    displaySeconds: 0,
    isPaused: false,
  );

  final bool shouldShow;
  final UpNextTriggerReason reason;
  final int displaySeconds;
  final bool isPaused;

  @override
  bool operator ==(Object other) =>
      other is _UpNextDiscreteState &&
      other.shouldShow == shouldShow &&
      other.reason == reason &&
      other.displaySeconds == displaySeconds &&
      other.isPaused == isPaused;

  @override
  int get hashCode => Object.hash(shouldShow, reason, displaySeconds, isPaused);
}

/// Sleek Infuse 8 floating "Up Next / 即将播放下一集" glassmorphic overlay card.
class UpNextOverlay extends StatefulWidget {
  const UpNextOverlay({
    super.key,
    required this.positionListenable,
    required this.durationListenable,
    required this.nextItem,
    this.playingListenable,
    this.playing = true,
    this.skipSegments = const [],
    this.chapters = const [],
    this.externalSecondsLeft,
    this.externalTotalSeconds = 8,
    this.triggerWindow = kUpNextDefaultTriggerWindow,
    this.dismissed = false,
    this.isInPipMode = false,
    this.isInPipModeListenable,
    this.isDiscMenuActive = false,
    this.isLocked = false,
    this.autoAdvanceOnCountdown = false,
    this.autoAdvanceSeconds = kUpNextDefaultOutroCountdownSeconds,
    this.onPrefetchNextEpisode,
    required this.onPlayNow,
    required this.onDismiss,
  });

  final ValueListenable<Duration> positionListenable;
  final ValueListenable<Duration> durationListenable;
  final FiraMediaItem? nextItem;
  final ValueListenable<bool>? playingListenable;
  final bool playing;
  final List<FiraSkipSegment> skipSegments;
  final List<FiraPlayerChapter> chapters;
  final int? externalSecondsLeft;
  final int externalTotalSeconds;
  final Duration triggerWindow;
  final bool dismissed;
  final bool isInPipMode;
  final ValueListenable<bool>? isInPipModeListenable;
  final bool isDiscMenuActive;
  final bool isLocked;

  /// When true (and [externalSecondsLeft] is null), runs a clean internal 1s
  /// countdown timer while actively playing in the trigger window and triggers
  /// [onPlayNow] at 0. Automatically cancelled on pause, seek-back, dismiss,
  /// PiP, disc menu, or dispose.
  final bool autoAdvanceOnCountdown;
  final int autoAdvanceSeconds;

  /// Optional callback invoked at most once per [nextItem] when playback enters
  /// the Up Next trigger window, enabling speculative target pre-resolution.
  final ValueChanged<FiraMediaItem>? onPrefetchNextEpisode;

  final VoidCallback onPlayNow;
  final VoidCallback onDismiss;

  @override
  State<UpNextOverlay> createState() => _UpNextOverlayState();
}

class _UpNextOverlayState extends State<UpNextOverlay> {
  Timer? _countdownTimer;
  int? _timerSecondsLeft;
  int _timerInitialSeconds = kUpNextDefaultOutroCountdownSeconds;
  bool _localDismissed = false;
  bool _autoAdvanceFired = false;
  String? _prefetchedItemUid;
  UpNextTriggerState _lastTrigger = UpNextTriggerState.hidden;
  _UpNextDiscreteState _lastDisplayState = _UpNextDiscreteState.hidden;

  bool get _isPlaying => widget.playingListenable?.value ?? widget.playing;
  bool get _inPip =>
      widget.isInPipMode || (widget.isInPipModeListenable?.value ?? false);
  bool get _effectiveDismissed => widget.dismissed || _localDismissed;

  @override
  void initState() {
    super.initState();
    _attachListeners(widget);
    _syncFromSignals(allowSetState: false);
  }

  @override
  void didUpdateWidget(covariant UpNextOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionListenable != widget.positionListenable ||
        oldWidget.durationListenable != widget.durationListenable ||
        oldWidget.playingListenable != widget.playingListenable ||
        oldWidget.isInPipModeListenable != widget.isInPipModeListenable) {
      _detachListeners(oldWidget);
      _attachListeners(widget);
    }
    if (oldWidget.nextItem?.uid != widget.nextItem?.uid) {
      _localDismissed = false;
      _autoAdvanceFired = false;
      _prefetchedItemUid = null;
      _cancelTimer(resetRemaining: true);
    }
    _syncFromSignals(allowSetState: false);
  }

  void _attachListeners(UpNextOverlay w) {
    w.positionListenable.addListener(_onSignalChanged);
    w.durationListenable.addListener(_onSignalChanged);
    w.playingListenable?.addListener(_onSignalChanged);
    w.isInPipModeListenable?.addListener(_onSignalChanged);
  }

  void _detachListeners(UpNextOverlay w) {
    w.positionListenable.removeListener(_onSignalChanged);
    w.durationListenable.removeListener(_onSignalChanged);
    w.playingListenable?.removeListener(_onSignalChanged);
    w.isInPipModeListenable?.removeListener(_onSignalChanged);
  }

  void _onSignalChanged() {
    if (!mounted) return;
    _syncFromSignals(allowSetState: true);
  }

  _UpNextDiscreteState _deriveDisplayState(UpNextTriggerState trigger) {
    if (!trigger.shouldShow || widget.nextItem == null) {
      return _UpNextDiscreteState.hidden;
    }
    return _UpNextDiscreteState(
      shouldShow: true,
      reason: trigger.reason,
      displaySeconds: _timerSecondsLeft ?? trigger.countdownSeconds,
      isPaused: !_isPlaying && widget.externalSecondsLeft == null,
    );
  }

  void _syncFromSignals({required bool allowSetState}) {
    final trigger = _currentTrigger();
    _reconcileTimer(trigger);
    final nextItem = widget.nextItem;
    if (trigger.shouldShow &&
        nextItem != null &&
        _prefetchedItemUid != nextItem.uid) {
      _prefetchedItemUid = nextItem.uid;
      widget.onPrefetchNextEpisode?.call(nextItem);
    }
    final nextDisplay = _deriveDisplayState(trigger);
    _lastTrigger = trigger;
    if (nextDisplay == _lastDisplayState) return;
    _lastDisplayState = nextDisplay;
    if (allowSetState && mounted) {
      setState(() {});
    }
  }

  UpNextTriggerState _currentTrigger() => evaluateUpNextTrigger(
    nextItem: widget.nextItem,
    position: widget.positionListenable.value,
    duration: widget.durationListenable.value,
    skipSegments: widget.skipSegments,
    chapters: widget.chapters,
    externalSecondsLeft: widget.externalSecondsLeft,
    externalTotalSeconds: widget.externalTotalSeconds,
    triggerWindow: widget.triggerWindow,
    dismissed: _effectiveDismissed,
    isInPipMode: _inPip,
    isDiscMenuActive: widget.isDiscMenuActive,
    isLocked: widget.isLocked,
  );

  void _cancelTimer({required bool resetRemaining}) {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (resetRemaining) {
      _timerSecondsLeft = null;
    }
  }

  void _reconcileTimer(UpNextTriggerState trigger) {
    if (!widget.autoAdvanceOnCountdown ||
        widget.externalSecondsLeft != null ||
        !trigger.shouldShow ||
        _autoAdvanceFired) {
      // Cancel & reset whenever user seeks back out of the trigger window,
      // dismisses, enters PiP/disc menu, or external countdown takes over.
      _cancelTimer(resetRemaining: !trigger.shouldShow || _effectiveDismissed);
      return;
    }

    if (!_isPlaying) {
      // Pause freezes countdown and cancels active timer cleanly.
      _cancelTimer(resetRemaining: false);
      return;
    }

    if (_countdownTimer != null) return;

    final startSeconds = _timerSecondsLeft ??
        (trigger.reason == UpNextTriggerReason.finalWindow
            ? trigger.countdownSeconds.clamp(1, widget.triggerWindow.inSeconds)
            : widget.autoAdvanceSeconds.clamp(1, 60));
    _timerInitialSeconds =
        _timerSecondsLeft == null ? startSeconds : _timerInitialSeconds;
    _timerSecondsLeft = startSeconds;

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = (_timerSecondsLeft ?? 1) - 1;
      if (next <= 0) {
        timer.cancel();
        _countdownTimer = null;
        _autoAdvanceFired = true;
        setState(() {
          _timerSecondsLeft = 0;
          _lastDisplayState = _deriveDisplayState(_lastTrigger);
        });
        widget.onPlayNow();
      } else {
        setState(() {
          _timerSecondsLeft = next;
          _lastDisplayState = _deriveDisplayState(_lastTrigger);
        });
      }
    });
  }

  void _handleDismiss() {
    _cancelTimer(resetRemaining: true);
    setState(() {
      _localDismissed = true;
      _lastTrigger = UpNextTriggerState.hidden;
      _lastDisplayState = _UpNextDiscreteState.hidden;
    });
    widget.onDismiss();
  }

  void _handlePlayNow() {
    _cancelTimer(resetRemaining: true);
    _autoAdvanceFired = true;
    widget.onPlayNow();
  }

  @override
  void dispose() {
    _cancelTimer(resetRemaining: true);
    _detachListeners(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trigger = _lastTrigger;
    final nextItem = widget.nextItem;
    if (!trigger.shouldShow || nextItem == null) {
      return const SizedBox.shrink();
    }

    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final colors = context.firaColors;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final horizontalReserve = viewportWidth < 780
        ? FiraSpacing.md * 2
        : FiraSpacing.xl * 2;
    final cardWidth = (viewportWidth - horizontalReserve).clamp(248.0, 344.0);

    final displaySeconds = _timerSecondsLeft ?? trigger.countdownSeconds;
    final displayProgress = _timerSecondsLeft != null && _timerInitialSeconds > 0
        ? (_timerSecondsLeft! / _timerInitialSeconds).clamp(0.0, 1.0)
        : trigger.progress;

    final episodeLabel = formatUpNextEpisodeLabel(nextItem);
    final headerText = !_isPlaying && widget.externalSecondsLeft == null
        ? (zh ? '即将播放下一集 · 已暂停' : 'UP NEXT · PAUSED')
        : (zh
              ? '即将播放下一集 · ${displaySeconds}s'
              : 'UP NEXT · ${displaySeconds}s');

    final card = SizedBox(
      key: const Key('up_next_overlay'),
      width: cardWidth,
      child: FiraGlassSurface(
        tier: FiraGlassTier.panel,
        enableDesktopBlur: true,
        showSpecularRim: true,
        showShadow: true,
        tintColor: FiraPalette.darkSurfaceElevated,
        opacity: 0.84,
        borderRadius: BorderRadius.circular(FiraRadius.xl - 4),
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _UpNextThumbnail(
                        item: nextItem,
                        colors: colors,
                      ),
                      const SizedBox(width: FiraSpacing.md),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              headerText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: FiraPalette.darkFlameGold,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.4,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(height: FiraSpacing.xs),
                            Text(
                              episodeLabel,
                              key: const Key('up_next_episode_label'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: FiraPalette.darkOnSurface,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                height: 1.25,
                              ),
                            ),
                            if (nextItem.durationMs > 0) ...[
                              const SizedBox(height: 3),
                              Text(
                                '${(nextItem.durationMs / 60000).round()} min',
                                style: const TextStyle(
                                  color: FiraPalette.darkOnSurfaceVariant,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.md),
                  _UpNextCountdownBar(
                    progress: displayProgress,
                    accentColor: colors.accent,
                    disableAnimations: disableAnimations,
                  ),
                  const SizedBox(height: FiraSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('up_next_play_now_btn'),
                          style: FilledButton.styleFrom(
                            backgroundColor: FiraPalette.cinemaWhiteButton,
                            foregroundColor: FiraPalette.cinemaWhiteInk,
                            minimumSize: const Size(0, 38),
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.md,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                FiraRadius.button,
                              ),
                            ),
                          ),
                          onPressed: _handlePlayNow,
                          icon: const Icon(Icons.play_arrow_rounded, size: 18),
                          label: Text(
                            zh ? '立即播放' : 'Play Now',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      TextButton(
                        key: const Key('up_next_dismiss_btn'),
                        style: TextButton.styleFrom(
                          foregroundColor: FiraPalette.darkOnSurfaceVariant,
                          minimumSize: const Size(0, 38),
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.md,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              FiraRadius.button,
                            ),
                          ),
                        ),
                        onPressed: _handleDismiss,
                        child: Text(
                          zh ? '取消' : 'Dismiss',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );

    if (disableAnimations) return card;
    return TweenAnimationBuilder<double>(
      key: ValueKey('up_next_anim_${nextItem.uid}'),
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: FiraDurations.normal,
      curve: FiraCurves.cinema,
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1.0 - t) * 14.0),
          child: child,
        ),
      ),
      child: card,
    );
  }
}

class _UpNextCountdownBar extends StatelessWidget {
  const _UpNextCountdownBar({
    required this.progress,
    required this.accentColor,
    required this.disableAnimations,
  });

  final double progress;
  final Color accentColor;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context) {
    final clamped = progress.clamp(0.0, 1.0);
    return ClipRRect(
      key: const Key('up_next_countdown_bar'),
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: SizedBox(
        height: 3.5,
        child: ColoredBox(
          color: FiraPalette.glassSurface,
          child: Align(
            alignment: Alignment.centerLeft,
            child: AnimatedFractionallySizedBox(
              duration: disableAnimations ? Duration.zero : FiraDurations.fast,
              curve: FiraCurves.standard,
              widthFactor: clamped,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accentColor,
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UpNextThumbnail extends StatelessWidget {
  const _UpNextThumbnail({
    required this.item,
    required this.colors,
  });

  final FiraMediaItem item;
  final FiraColors colors;

  @override
  Widget build(BuildContext context) {
    final artPath = (item.backdropPath?.trim().isNotEmpty ?? false)
        ? item.backdropPath!.trim()
        : (item.posterPath?.trim().isNotEmpty ?? false)
        ? item.posterPath!.trim()
        : null;

    Widget artwork;
    if (artPath != null &&
        (artPath.startsWith('http://') || artPath.startsWith('https://'))) {
      artwork = Image.network(
        artPath,
        fit: BoxFit.cover,
        cacheWidth: 240,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _UpNextPlaceholderArt(colors: colors),
      );
    } else if (artPath != null && !kIsWeb && File(artPath).existsSync()) {
      artwork = Image.file(
        File(artPath),
        fit: BoxFit.cover,
        cacheWidth: 240,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _UpNextPlaceholderArt(colors: colors),
      );
    } else {
      artwork = _UpNextPlaceholderArt(colors: colors);
    }

    return ClipRRect(
      key: const Key('up_next_thumbnail'),
      borderRadius: BorderRadius.circular(FiraRadius.sm),
      child: SizedBox(
        width: 112,
        height: 63,
        child: Stack(
          fit: StackFit.expand,
          children: [
            artwork,
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: FiraPalette.hairlineBorder.withValues(alpha: 0.2),
                ),
                borderRadius: BorderRadius.circular(FiraRadius.sm),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UpNextPlaceholderArt extends StatelessWidget {
  const _UpNextPlaceholderArt({required this.colors});

  final FiraColors colors;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.surfaceVariant, FiraPalette.oledBackground],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.movie_creation_outlined,
          size: 22,
          color: FiraPalette.darkOnSurface.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}
