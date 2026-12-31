// Infuse 8 style floating Movie Post-Play Recommendation Summary card.
//
// Activates ONLY for standalone movies (no queued next episode, not optical
// disc menu, not PiP, not locked, not dismissed, not live IPTV) during an
// Outro segment, the final 20 seconds, or after playback completion.
//
// Reuses `similarItemsProvider(itemId)` safely (skipped for `itemId <= 0` or
// isolated NSFW UIDs), supports optimistic Favorite & Mark Watched toggles with
// rollback on error, preserves `Key('player_end_overlay')` on completion, uses
// 4-locale `FiraLocaleText`, and strictly sources colors from `FiraColors`.

import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_platform_session.dart' show isIsolatedNsfwItemUid;

/// Default final playback window during which the Movie Post-Play summary
/// appears for standalone movies.
const Duration kMoviePostPlayDefaultTriggerWindow = Duration(seconds: 20);

/// Why the Movie Post-Play Recommendation Summary overlay is triggered.
enum MoviePostPlayTriggerReason {
  none,
  finalWindow,
  outroSegment,
  postCompletion,
}

/// Snapshot of Movie Post-Play visibility, reason, and remaining duration.
@immutable
class MoviePostPlayTriggerState {
  const MoviePostPlayTriggerState({
    required this.shouldShow,
    required this.reason,
    required this.remaining,
  });

  static const MoviePostPlayTriggerState hidden = MoviePostPlayTriggerState(
    shouldShow: false,
    reason: MoviePostPlayTriggerReason.none,
    remaining: Duration.zero,
  );

  final bool shouldShow;
  final MoviePostPlayTriggerReason reason;
  final Duration remaining;
}

/// Returns true when [target] represents a live IPTV/channel stream that should
/// never display a standalone movie post-play summary card.
bool isLiveIptvPlaybackTarget({
  required FiraPlaybackTarget target,
  bool hasChannelSwitchCallbacks = false,
  Duration duration = Duration.zero,
}) {
  if (hasChannelSwitchCallbacks) return true;
  final uid = target.itemUid.toLowerCase();
  if (uid.startsWith('iptv:') || uid.startsWith('live:')) return true;
  final container = target.container.toLowerCase();
  if (container == 'iptv' || container == 'live') return true;
  if (duration <= Duration.zero && target.durationMs <= 0) {
    final uri = target.uri.toLowerCase();
    if (uri.contains('/live/') || uri.endsWith('.ts')) return true;
  }
  return false;
}

/// Pure trigger evaluation for the Movie Post-Play overlay (unit-testable).
///
/// Never triggers when:
/// - `hasNextInQueue == true` (episodic playback uses `UpNextOverlay`)
/// - `isDiscMenuActive == true`
/// - `isInPipMode == true`
/// - `isLocked == true`
/// - `dismissed == true`
/// - `isLiveIptv == true`
MoviePostPlayTriggerState evaluateMoviePostPlayTrigger({
  required bool hasNextInQueue,
  required bool playbackEnded,
  required Duration position,
  required Duration duration,
  List<FiraSkipSegment> skipSegments = const [],
  List<FiraPlayerChapter> chapters = const [],
  Duration triggerWindow = kMoviePostPlayDefaultTriggerWindow,
  bool isDiscMenuActive = false,
  bool isInPipMode = false,
  bool isLocked = false,
  bool dismissed = false,
  bool isLiveIptv = false,
}) {
  if (hasNextInQueue ||
      isDiscMenuActive ||
      isInPipMode ||
      isLocked ||
      dismissed ||
      isLiveIptv) {
    return MoviePostPlayTriggerState.hidden;
  }

  // 1. Stream reached completion.
  if (playbackEnded) {
    return const MoviePostPlayTriggerState(
      shouldShow: true,
      reason: MoviePostPlayTriggerReason.postCompletion,
      remaining: Duration.zero,
    );
  }

  // 2. Entered an Outro / ED skip segment or detected Outro chapter.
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
    return MoviePostPlayTriggerState(
      shouldShow: true,
      reason: MoviePostPlayTriggerReason.outroSegment,
      remaining: rem,
    );
  }

  // 3. Final window (default 20s) of a standalone movie.
  if (duration > triggerWindow && position > Duration.zero) {
    final remaining = duration - position;
    if (remaining >= Duration.zero && remaining <= triggerWindow) {
      return MoviePostPlayTriggerState(
        shouldShow: true,
        reason: MoviePostPlayTriggerReason.finalWindow,
        remaining: remaining,
      );
    }
  }

  return MoviePostPlayTriggerState.hidden;
}

/// Pure contrast ratio helper implementing WCAG 2.1 luminance ratio.
double wcagContrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

/// Picks the higher-contrast foreground (`darkOnSurface` vs `lightOnSurface`)
/// against [background] using the actual WCAG luminance contrast formula.
Color readableOnColor(Color background) {
  const lightInk = FiraPalette.lightOnSurface;
  const darkInk = FiraPalette.darkOnSurface;
  return wcagContrastRatio(darkInk, background) >=
          wcagContrastRatio(lightInk, background)
      ? darkInk
      : lightInk;
}

/// Combined state machine decision for standalone movie post-play vs
/// fallback `PlayerEndOverlay` (prevents dead EOF screens for episodic/locked
/// playback and keeps pre-end credits dismissal independent from completion).
@immutable
class MoviePostPlayHostDecision {
  const MoviePostPlayHostDecision({
    required this.showPostPlay,
    required this.showFallbackEndOverlay,
    required this.reason,
    required this.dismissedPreEnd,
    required this.dismissedCompleted,
  });

  final bool showPostPlay;
  final bool showFallbackEndOverlay;
  final MoviePostPlayTriggerReason reason;
  final bool dismissedPreEnd;
  final bool dismissedCompleted;
}

/// Resolves whether to display [MoviePostPlayOverlay], fallback
/// `PlayerEndOverlay` (when EOF is reached while standalone post-play is
/// suppressed by queue/live/lock), or neither.
MoviePostPlayHostDecision resolveMoviePostPlayHostDecision({
  required bool hasNextInQueue,
  required bool playbackEnded,
  required Duration position,
  required Duration duration,
  required bool dismissedPreEnd,
  required bool dismissedCompleted,
  List<FiraSkipSegment> skipSegments = const [],
  List<FiraPlayerChapter> chapters = const [],
  Duration triggerWindow = kMoviePostPlayDefaultTriggerWindow,
  bool isDiscMenuActive = false,
  bool isInPipMode = false,
  bool isLocked = false,
  bool isLiveIptv = false,
}) {
  final preEndRaw = evaluateMoviePostPlayTrigger(
    hasNextInQueue: hasNextInQueue,
    playbackEnded: false,
    position: position,
    duration: duration,
    skipSegments: skipSegments,
    chapters: chapters,
    triggerWindow: triggerWindow,
    isDiscMenuActive: isDiscMenuActive,
    isInPipMode: isInPipMode,
    isLocked: isLocked,
    dismissed: false,
    isLiveIptv: isLiveIptv,
  );
  final nextDismissedPreEnd = preEndRaw.shouldShow ? dismissedPreEnd : false;
  final nextDismissedCompleted = playbackEnded ? dismissedCompleted : false;

  final effectiveDismissed =
      playbackEnded ? nextDismissedCompleted : nextDismissedPreEnd;
  final state = evaluateMoviePostPlayTrigger(
    hasNextInQueue: hasNextInQueue,
    playbackEnded: playbackEnded,
    position: position,
    duration: duration,
    skipSegments: skipSegments,
    chapters: chapters,
    triggerWindow: triggerWindow,
    isDiscMenuActive: isDiscMenuActive,
    isInPipMode: isInPipMode,
    isLocked: isLocked,
    dismissed: effectiveDismissed,
    isLiveIptv: isLiveIptv,
  );
  if (state.shouldShow) {
    return MoviePostPlayHostDecision(
      showPostPlay: true,
      showFallbackEndOverlay: false,
      reason: state.reason,
      dismissedPreEnd: nextDismissedPreEnd,
      dismissedCompleted: nextDismissedCompleted,
    );
  }

  final fallbackEnd =
      playbackEnded &&
      !isInPipMode &&
      !isDiscMenuActive &&
      (hasNextInQueue || isLiveIptv || isLocked);
  return MoviePostPlayHostDecision(
    showPostPlay: false,
    showFallbackEndOverlay: fallbackEnd,
    reason: MoviePostPlayTriggerReason.none,
    dismissedPreEnd: nextDismissedPreEnd,
    dismissedCompleted: nextDismissedCompleted,
  );
}

/// Cinema-grade glassmorphic post-play summary card for standalone movies.
class MoviePostPlayOverlay extends ConsumerStatefulWidget {
  const MoviePostPlayOverlay({
    super.key,
    required this.title,
    required this.reason,
    required this.onReplay,
    required this.onDismiss,
    this.onExit,
    this.itemId = 0,
    this.itemUid = '',
    this.isSensitive = false,
    this.initialFavorite = false,
    this.initialWatched = false,
    this.onToggleFavorite,
    this.onToggleWatched,
    this.similarItems,
    this.onSelectSimilar,
  });

  final String title;
  final MoviePostPlayTriggerReason reason;
  final VoidCallback onReplay;
  final VoidCallback onDismiss;
  final VoidCallback? onExit;
  final int itemId;
  final String itemUid;
  final bool isSensitive;
  final bool initialFavorite;
  final bool initialWatched;
  final Future<void> Function(bool nextFavorite)? onToggleFavorite;
  final Future<void> Function(bool nextWatched)? onToggleWatched;
  final List<FiraMediaItem>? similarItems;
  final ValueChanged<FiraMediaItem>? onSelectSimilar;

  @override
  ConsumerState<MoviePostPlayOverlay> createState() =>
      _MoviePostPlayOverlayState();
}

class _MoviePostPlayOverlayState extends ConsumerState<MoviePostPlayOverlay> {
  late bool _favorite;
  late bool _watched;
  bool _favoriteBusy = false;
  bool _watchedBusy = false;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    _favorite = widget.initialFavorite;
    _watched = widget.initialWatched;
  }

  @override
  void didUpdateWidget(covariant MoviePostPlayOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemId != widget.itemId) {
      _favorite = widget.initialFavorite;
      _watched = widget.initialWatched;
      _favoriteBusy = false;
      _watchedBusy = false;
      _actionError = null;
      return;
    }
    if (!_favoriteBusy && oldWidget.initialFavorite != widget.initialFavorite) {
      _favorite = widget.initialFavorite;
    }
    if (!_watchedBusy && oldWidget.initialWatched != widget.initialWatched) {
      _watched = widget.initialWatched;
    }
  }

  bool get _canLoadSimilar =>
      !widget.isSensitive &&
      widget.itemId > 0 &&
      !isIsolatedNsfwItemUid(widget.itemUid);

  Future<void> _handleToggleFavorite() async {
    final handler = widget.onToggleFavorite;
    if (handler == null || _favoriteBusy) return;
    final previous = _favorite;
    final next = !previous;
    setState(() {
      _favorite = next;
      _favoriteBusy = true;
      _actionError = null;
    });
    try {
      await handler(next);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _favorite = previous;
        _actionError = FiraLocaleText.of(
          context,
          en: 'Could not update favorite status.',
          zhHans: '收藏状态更新失败，已恢复。',
          zhHant: '收藏狀態更新失敗，已還原。',
          ja: 'お気に入りの更新に失敗しました。',
        );
      });
    } finally {
      if (mounted) {
        setState(() => _favoriteBusy = false);
      }
    }
  }

  Future<void> _handleToggleWatched() async {
    final handler = widget.onToggleWatched;
    if (handler == null || _watchedBusy) return;
    final previous = _watched;
    final next = !previous;
    setState(() {
      _watched = next;
      _watchedBusy = true;
      _actionError = null;
    });
    try {
      await handler(next);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _watched = previous;
        _actionError = FiraLocaleText.of(
          context,
          en: 'Could not update watched status.',
          zhHans: '已看状态更新失败，已恢复。',
          zhHant: '已看狀態更新失敗，已還原。',
          ja: '視聴済み状態の更新に失敗しました。',
        );
      });
    } finally {
      if (mounted) {
        setState(() => _watchedBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final isCompleted =
        widget.reason == MoviePostPlayTriggerReason.postCompletion;
    final screen = MediaQuery.sizeOf(context);
    final isCompact = screen.width < 600;
    final maxCardWidth = isCompact ? screen.width - FiraSpacing.lg * 2 : 520.0;
    final maxCardHeight = (screen.height - 96.0).clamp(220.0, 620.0);

    final List<FiraMediaItem> recommendations;
    bool loadingSimilar = false;
    if (!_canLoadSimilar) {
      recommendations = const [];
    } else if (widget.similarItems != null) {
      recommendations = widget.similarItems!
          .where((m) => m.id != widget.itemId)
          .take(10)
          .toList(growable: false);
    } else {
      final similarAsync = ref.watch(similarItemsProvider(widget.itemId));
      loadingSimilar = similarAsync.isLoading;
      recommendations = (similarAsync.asData?.value ?? const <FiraMediaItem>[])
          .where((m) => m.id != widget.itemId)
          .take(10)
          .toList(growable: false);
    }

    final pillLabel = isCompleted
        ? FiraLocaleText.of(
            context,
            en: 'Playback Finished',
            zhHans: '播放完毕',
            zhHant: '播放完畢',
            ja: '再生完了',
          )
        : FiraLocaleText.of(
            context,
            en: 'Credits Rolling',
            zhHans: '片尾彩蛋 / 即将结束',
            zhHant: '片尾字幕 / 即將結束',
            ja: 'まもなく終了',
          );

    final headingText = isCompleted
        ? FiraLocaleText.of(
            context,
            en: 'Finished Watching',
            zhHans: '观影完成',
            zhHant: '觀影完成',
            ja: '視聴完了',
          )
        : FiraLocaleText.of(
            context,
            en: 'Up Next For You',
            zhHans: '影片即将结束',
            zhHant: '影片即將結束',
            ja: '次のおすすめ',
          );

    final favLabel = _favorite
        ? FiraLocaleText.of(
            context,
            en: 'Favorited',
            zhHans: '已收藏',
            zhHant: '已收藏',
            ja: 'お気に入り済み',
          )
        : FiraLocaleText.of(
            context,
            en: 'Favorite',
            zhHans: '收藏',
            zhHant: '收藏',
            ja: 'お気に入り',
          );

    final watchedLabel = _watched
        ? FiraLocaleText.of(
            context,
            en: 'Watched',
            zhHans: '已看',
            zhHant: '已看',
            ja: '視聴済み',
          )
        : FiraLocaleText.of(
            context,
            en: 'Mark Watched',
            zhHans: '标记已看',
            zhHant: '標記已看',
            ja: '視聴済みにする',
          );

    final replayLabel = FiraLocaleText.of(
      context,
      en: 'Replay',
      zhHans: '重新播放',
      zhHant: '重新播放',
      ja: 'もう一度再生',
    );

    final exitLabel = FiraLocaleText.of(
      context,
      en: 'Exit',
      zhHans: '退出播放',
      zhHant: '退出播放',
      ja: '終了',
    );

    final dismissTooltip = FiraLocaleText.of(
      context,
      en: 'Dismiss',
      zhHans: '关闭卡片',
      zhHant: '關閉卡片',
      ja: '閉じる',
    );

    final similarHeading = FiraLocaleText.of(
      context,
      en: 'Similar Recommendations',
      zhHans: '相似推荐',
      zhHant: '相似推薦',
      ja: '関連作品',
    );

    final card = RepaintBoundary(
      child: FocusTraversalGroup(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxCardWidth,
            maxHeight: maxCardHeight,
          ),
          child: FiraGlassSurface(
            key: const Key('movie_post_play_overlay'),
            tier: FiraGlassTier.panel,
            enableDesktopBlur: true,
            showSpecularRim: true,
            showShadow: true,
            tintColor: colors.surfaceElevated,
            opacity: isLight ? 0.94 : 0.90,
            borderRadius: BorderRadius.circular(FiraRadius.xl - 4),
            padding: EdgeInsets.all(
              isCompact ? FiraSpacing.md : FiraSpacing.lg,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                key: const Key('movie_post_play_status_pill'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: FiraSpacing.sm,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.accentSoft,
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.pill,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      isCompleted
                                          ? Icons.check_circle_rounded
                                          : Icons.auto_awesome_rounded,
                                      size: 13,
                                      color: colors.accent,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        pillLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: colors.accent,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: FiraSpacing.xs + 2),
                              Text(
                                headingText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.onSurface,
                                  fontSize: isCompact ? 17 : 19,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (widget.title.trim().isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  widget.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 13,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: FiraSpacing.xs),
                        IconButton(
                          key: const Key('movie_post_play_dismiss_btn'),
                          tooltip: dismissTooltip,
                          onPressed: widget.onDismiss,
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                          ),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    if (_actionError != null) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        _actionError!,
                        style: TextStyle(
                          color: colors.danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: FiraSpacing.md),
                    Wrap(
                      spacing: FiraSpacing.xs + 2,
                      runSpacing: FiraSpacing.xs + 2,
                      children: [
                        FilledButton.icon(
                          key: const Key('player_end_replay_btn'),
                          autofocus: isCompleted,
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.accent,
                            foregroundColor: colors.onAccent,
                            minimumSize: const Size(0, 40),
                          ),
                          onPressed: widget.onReplay,
                          icon: const Icon(Icons.replay_rounded, size: 17),
                          label: Text(replayLabel),
                        ),
                        if (widget.onToggleFavorite != null)
                          _PostPlayToggleButton(
                            buttonKey: const Key(
                              'movie_post_play_favorite_btn',
                            ),
                            active: _favorite,
                            busy: _favoriteBusy,
                            activeBg: colors.danger,
                            inactiveBg: colors.surfaceVariant,
                            activeFg: readableOnColor(colors.danger),
                            inactiveFg: colors.onSurface,
                            icon: _favorite
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            label: favLabel,
                            onPressed: _handleToggleFavorite,
                          ),
                        if (widget.onToggleWatched != null)
                          _PostPlayToggleButton(
                            buttonKey: const Key('movie_post_play_watched_btn'),
                            active: _watched,
                            busy: _watchedBusy,
                            activeBg: colors.accentSoft,
                            inactiveBg: colors.surfaceVariant,
                            activeFg: colors.accent,
                            inactiveFg: colors.onSurface,
                            icon: _watched
                                ? Icons.check_circle_rounded
                                : Icons.check_circle_outline_rounded,
                            label: watchedLabel,
                            onPressed: _handleToggleWatched,
                          ),
                        if (widget.onExit != null && isCompleted)
                          OutlinedButton.icon(
                            key: const Key('player_end_exit_btn'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: colors.onSurface,
                              side: BorderSide(color: colors.outline),
                              minimumSize: const Size(0, 40),
                            ),
                            onPressed: widget.onExit,
                            icon: const Icon(
                              Icons.exit_to_app_rounded,
                              size: 17,
                            ),
                            label: Text(exitLabel),
                          ),
                      ],
                    ),
                    if (_canLoadSimilar &&
                        (loadingSimilar || recommendations.isNotEmpty)) ...[
                      const SizedBox(height: FiraSpacing.md),
                      Text(
                        similarHeading,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs + 2),
                      if (loadingSimilar && recommendations.isEmpty)
                        SizedBox(
                          height: 112,
                          child: Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.accent,
                              ),
                            ),
                          ),
                        )
                      else
                        SizedBox(
                          height: isCompact ? 148 : 158,
                          child: ListView.separated(
                            key: const Key('movie_post_play_similar_strip'),
                            scrollDirection: Axis.horizontal,
                            itemCount: recommendations.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: FiraSpacing.sm),
                            itemBuilder: (_, index) {
                              final item = recommendations[index];
                              return _SimilarPosterTile(
                                item: item,
                                colors: colors,
                                onTap: widget.onSelectSimilar == null
                                    ? null
                                    : () => widget.onSelectSimilar!(item),
                              );
                            },
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (isCompleted) {
      return Positioned.fill(
        child: ColoredBox(
          key: const Key('player_end_overlay'),
          color: FiraPalette.oledBackground.withValues(alpha: 0.78),
          child: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.sm,
                ),
                child: card,
              ),
            ),
          ),
        ),
      );
    }

    return Positioned(
      right: isCompact ? FiraSpacing.md : FiraSpacing.xl,
      left: isCompact ? FiraSpacing.md : null,
      bottom: isCompact ? 88 : 96,
      child: SafeArea(top: false, child: card),
    );
  }
}

class _PostPlayToggleButton extends StatelessWidget {
  const _PostPlayToggleButton({
    required this.buttonKey,
    required this.active,
    required this.busy,
    required this.activeBg,
    required this.inactiveBg,
    required this.activeFg,
    required this.inactiveFg,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final Key buttonKey;
  final bool active;
  final bool busy;
  final Color activeBg;
  final Color inactiveBg;
  final Color activeFg;
  final Color inactiveFg;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final bg = active ? activeBg : inactiveBg;
    final fg = active ? activeFg : inactiveFg;
    return Semantics(
      button: true,
      toggled: active,
      label: label,
      child: TextButton.icon(
        key: buttonKey,
        style: TextButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.sm + 4,
            vertical: FiraSpacing.xs + 2,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FiraRadius.pill),
          ),
        ),
        onPressed: busy ? null : onPressed,
        icon: busy
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: fg),
              )
            : Icon(icon, size: 17),
        label: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ),
    );
  }
}

class _SimilarPosterTile extends StatelessWidget {
  const _SimilarPosterTile({
    required this.item,
    required this.colors,
    required this.onTap,
  });

  final FiraMediaItem item;
  final FiraColors colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final rawPoster = (item.posterPath?.trim().isNotEmpty ?? false)
        ? item.posterPath!.trim()
        : (item.backdropPath?.trim().isNotEmpty ?? false)
        ? item.backdropPath!.trim()
        : null;

    Widget artwork;
    if (rawPoster != null &&
        (rawPoster.startsWith('http://') || rawPoster.startsWith('https://'))) {
      artwork = Image.network(
        rawPoster,
        fit: BoxFit.cover,
        cacheWidth: 220,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _SimilarPlaceholder(colors: colors),
      );
    } else if (rawPoster != null && !kIsWeb) {
      artwork = Image.file(
        File(rawPoster),
        fit: BoxFit.cover,
        cacheWidth: 220,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _SimilarPlaceholder(colors: colors),
      );
    } else {
      artwork = _SimilarPlaceholder(colors: colors);
    }

    return SizedBox(
      width: 92,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: Key('movie_post_play_similar_${item.id}'),
          borderRadius: BorderRadius.circular(FiraRadius.sm),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(FiraRadius.sm),
                  child: AspectRatio(aspectRatio: 2 / 3, child: artwork),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (item.year != null)
                Text(
                  '${item.year}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 10.5,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SimilarPlaceholder extends StatelessWidget {
  const _SimilarPlaceholder({required this.colors});

  final FiraColors colors;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.surfaceVariant, colors.surfaceElevated],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          size: 24,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }
}
