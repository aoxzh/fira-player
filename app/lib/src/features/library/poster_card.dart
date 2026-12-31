// 2026 影院无边框 2:3 电影海报卡片（1.04× 悬停轻浮 + 细微高光描边）与 16:9 宽屏继续观看 / 下一集卡片。

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../settings/poster_card_appearance_card.dart';
import 'poster_aspect_helper.dart';

bool _isCardActivateKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.select ||
    key == LogicalKeyboardKey.space ||
    key == LogicalKeyboardKey.gameButtonA;

void _scrollCardIntoViewOnFocus(BuildContext context, bool Function() isMounted) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!isMounted()) return;
    if (Scrollable.maybeOf(context) == null) return;
    Scrollable.ensureVisible(
      context,
      alignment: 0.5,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : FiraDurations.normal,
      curve: Curves.easeOutCubic,
    );
  });
}

/// 2:3 无边框影院海报卡片（支持 1.035× 悬停/聚焦微浮、按压回弹、柔光描边与播放徽标渐显）。
class PosterCard extends StatefulWidget {
  const PosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onQuickPlay,
    this.onSecondaryTapUp,
    this.onLongPress,
    this.unwatchedCount,
    this.heroTag,
    this.selectionMode = false,
    this.isSelected = false,
    this.onSelectionToggle,
    this.posterWidth,
    this.posterHeight,
    this.displayPrefs = PosterCardDisplayPrefs.defaults,
  });

  final FiraMediaItem item;
  final VoidCallback onTap;
  final VoidCallback? onQuickPlay;
  final ValueChanged<Offset>? onSecondaryTapUp;
  final VoidCallback? onLongPress;
  final int? unwatchedCount;
  final Object? heroTag;

  /// Optional batch multi-select state (F1).
  final bool selectionMode;
  final bool isSelected;
  final VoidCallback? onSelectionToggle;

  /// Optional intrinsic poster dimensions used to pick `BoxFit.cover` vs `BoxFit.contain`.
  final int? posterWidth;
  final int? posterHeight;

  /// User display customization preferences (rating/watched/format/titles).
  final PosterCardDisplayPrefs displayPrefs;

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final animDuration = disableAnimations ? Duration.zero : FiraDurations.fast;
    final highlighted = (!isMobile && _hovered) || _focused;
    final targetScale = _pressed
        ? 0.965
        : (highlighted ? 1.035 : 1.0);
    // Keep at most TWO corner micro-tags total (UI_DESIGN_SPEC §3.3 — no badge soup!)
    final prefs = widget.displayPrefs;
    final cornerBadge =
        prefs.showFormatBadge ? (item.hdrBadge ?? item.resolutionBadge) : null;
    final isEpisodic = item.kind == 'series' || item.kind == 'anime';
    final effectiveUnwatchedCount =
        widget.unwatchedCount ?? (isEpisodic ? item.childCount : 0);
    final hasRating = item.rating != null && item.rating! > 0;
    final showTopLeftWatched =
        !widget.selectionMode && prefs.showWatchedBadge && item.isWatched;
    final showTopLeftUnwatched =
        !widget.selectionMode &&
        prefs.showWatchedBadge &&
        !item.isWatched &&
        isEpisodic &&
        effectiveUnwatchedCount > 0;
    final showTopLeftRating =
        !widget.selectionMode &&
        !showTopLeftWatched &&
        !showTopLeftUnwatched &&
        prefs.showRatingBadge &&
        hasRating;
    final showTopRightRating =
        !widget.selectionMode &&
        !showTopLeftRating &&
        cornerBadge == null &&
        prefs.showRatingBadge &&
        hasRating;

    Widget artwork = _PosterArtwork(
      item: item,
      posterWidth: widget.posterWidth,
      posterHeight: widget.posterHeight,
    );
    if (widget.heroTag != null) {
      artwork = Hero(tag: widget.heroTag!, child: artwork);
    }

    final badgeInset = FiraSpacing.xs + 2;
    final concentricBadgeRadius = FiraRadius.concentricBorderRadius(
      FiraRadius.posterGrid,
      badgeInset,
    );

    Widget posterFrame = ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
      child: Stack(
        fit: StackFit.expand,
        children: [
          artwork,
          if (widget.selectionMode)
            Positioned(
              top: badgeInset,
              left: badgeInset,
              child: Container(
                key: Key('poster_select_badge_${item.id}'),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: widget.isSelected
                      ? colors.accent
                      : FiraPalette.oledBackground.withValues(alpha: 0.72),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.isSelected
                        ? colors.accent
                        : FiraPalette.cinemaWhiteButton.withValues(alpha: 0.85),
                    width: 1.5,
                  ),
                ),
                child: widget.isSelected
                    ? Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: colors.onAccent,
                      )
                    : null,
              ),
            )
          else if (showTopLeftWatched)
            Positioned(
              top: badgeInset,
              left: badgeInset,
              child: FiraGlassSurface(
                key: Key('poster_watched_badge_${item.id}'),
                tier: FiraGlassTier.pill,
                enableDesktopBlur: false,
                showSpecularRim: false,
                tintColor: FiraPalette.oledBackground,
                opacity: 0.80,
                borderRadius: concentricBadgeRadius,
                padding: const EdgeInsets.all(3.5),
                child: const Icon(
                  Icons.check_rounded,
                  size: 13,
                  color: FiraPalette.cinemaWhiteButton,
                ),
              ),
            )
          else if (showTopLeftUnwatched)
            Positioned(
              top: badgeInset,
              left: badgeInset,
              child: FiraGlassSurface(
                key: Key('poster_unwatched_pill_${item.id}'),
                tier: FiraGlassTier.pill,
                enableDesktopBlur: false,
                showSpecularRim: false,
                tintColor: FiraPalette.oledBackground,
                opacity: 0.82,
                borderRadius: concentricBadgeRadius,
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.xs + 3,
                  vertical: 2.5,
                ),
                child: Text(
                  '$effectiveUnwatchedCount',
                  style: const TextStyle(
                    color: FiraPalette.cinemaWhiteButton,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ),
            )
          else if (showTopLeftRating)
            Positioned(
              top: badgeInset,
              left: badgeInset,
              child: _buildRatingBadge(item, concentricBadgeRadius),
            ),
          if (cornerBadge != null)
            Positioned(
              top: badgeInset,
              right: badgeInset,
              child: FiraCinemaOverlayBadge(
                key: Key('poster_corner_badge_${item.id}'),
                label: cornerBadge,
              ),
            )
          else if (showTopRightRating)
            Positioned(
              top: badgeInset,
              right: badgeInset,
              child: _buildRatingBadge(item, concentricBadgeRadius),
            ),
          // 桌面悬停或键盘/TV 聚焦时平滑渐显柔和暗角 + 可直接点击播放的右下角快捷播放徽标
          if (!isMobile || _focused) ...[
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: highlighted ? 1.0 : 0.0,
                duration: animDuration,
                curve: FiraSprings.fastEffectsCurve,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.35, 1.0],
                      colors: [
                        Colors.transparent,
                        FiraPalette.oledBackground.withValues(alpha: 0.62),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: FiraSpacing.sm,
              bottom: FiraSpacing.sm + (item.progressFraction > 0 && !item.isWatched ? 4 : 0),
              child: IgnorePointer(
                ignoring: !highlighted || widget.onQuickPlay == null || widget.selectionMode,
                child: AnimatedOpacity(
                  opacity: highlighted ? 1.0 : 0.0,
                  duration: animDuration,
                  curve: FiraSprings.fastEffectsCurve,
                  child: AnimatedScale(
                    scale: highlighted ? (_pressed ? 0.90 : 1.0) : 0.80,
                    duration: animDuration,
                    curve: FiraSprings.fastSpatialCurve,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onQuickPlay,
                      child: Container(
                        key: Key('poster_hover_play_cue_${item.id}'),
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: FiraPalette.cinemaWhiteButton,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: FiraPalette.oledBackground.withValues(alpha: 0.45),
                              blurRadius: 12,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: const Icon(Icons.play_arrow_rounded, color: FiraPalette.cinemaWhiteInk, size: 22),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          // Specular hairline rim + crisp accent hover/focus/selection ring
          IgnorePointer(
            child: AnimatedContainer(
              key: Key('poster_focus_ring_${item.id}'),
              duration: animDuration,
              curve: FiraSprings.fastEffectsCurve,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
                border: Border.all(
                  color: (_focused || widget.isSelected)
                      ? colors.accent
                      : highlighted
                      ? colors.accent.withValues(alpha: 0.65)
                      : (isDark
                            ? Colors.white.withValues(alpha: 0.10)
                            : colors.hairlineBorder),
                  width: (_focused || widget.isSelected)
                      ? 2.5
                      : (highlighted ? 1.35 : 0.75),
                ),
              ),
            ),
          ),
          if (item.progressFraction > 0 && !item.isWatched)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: item.progressFraction,
                minHeight: 3,
                backgroundColor: FiraPalette.oledBackground.withValues(
                  alpha: 0.6,
                ),
                valueColor: AlwaysStoppedAnimation(colors.accent),
              ),
            ),
        ],
      ),
    );

    if (!isMobile || _focused || _pressed) {
      posterFrame = AnimatedScale(
        scale: disableAnimations ? 1.0 : targetScale,
        duration: animDuration,
        curve: FiraSprings.fastSpatialCurve,
        child: AnimatedContainer(
          duration: animDuration,
          curve: FiraSprings.fastEffectsCurve,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
            boxShadow: highlighted
                ? [
                    BoxShadow(
                      color: (isDark
                              ? FiraPalette.oledBackground
                              : colors.glassShadow)
                          .withValues(alpha: isDark ? 0.48 : 0.22),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: colors.accent.withValues(
                        alpha: _focused ? 0.34 : 0.16,
                      ),
                      blurRadius: _focused ? 18 : 14,
                      spreadRadius: _focused ? 1.0 : 0.0,
                    ),
                  ]
                : const [],
          ),
          child: posterFrame,
        ),
      );
    }

    final column = Focus(
      onFocusChange: (hasFocus) {
        if (_focused != hasFocus) setState(() => _focused = hasFocus);
        if (hasFocus) {
          _scrollCardIntoViewOnFocus(context, () => mounted);
        }
      },
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && _isCardActivateKey(event.logicalKey)) {
          if (widget.selectionMode) {
            (widget.onSelectionToggle ?? widget.onTap)();
          } else {
            widget.onTap();
          }
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.contextMenu &&
            widget.onLongPress != null) {
          widget.onLongPress!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.selectionMode
            ? (widget.onSelectionToggle ?? widget.onTap)
            : widget.onTap,
        onSecondaryTapUp: widget.onSecondaryTapUp != null
            ? (details) => widget.onSecondaryTapUp!(details.globalPosition)
            : null,
        onLongPress: widget.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: posterFrame),
            if (prefs.showCardTitles) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                item.title,
                key: Key('poster_card_title_${item.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _subtitleOf(item),
                key: Key('poster_card_subtitle_${item.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? column
          : MouseRegion(
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() {
                _hovered = false;
                _pressed = false;
              }),
              cursor: SystemMouseCursors.click,
              child: column,
            ),
    );
  }

  Widget _buildRatingBadge(FiraMediaItem item, BorderRadius radius) =>
      FiraCinemaOverlayBadge(
        key: Key('poster_rating_badge_${item.id}'),
        icon: Icons.star_rounded,
        iconSize: 11,
        label: item.rating!.toStringAsFixed(1),
        opacity: 0.84,
        borderRadius: radius,
      );

  String _subtitleOf(FiraMediaItem m) {
    final parts = <String>[];
    if (m.year != null) parts.add('${m.year}');
    if (m.rating != null && m.rating! > 0) {
      parts.add('★ ${m.rating!.toStringAsFixed(1)}');
    } else if (m.kind == 'series' && m.childCount > 0) {
      parts.add('${m.childCount} EP');
    } else if (m.videoCodec != null && m.videoCodec!.isNotEmpty) {
      parts.add(m.videoCodec!.toUpperCase());
    }
    return parts.isEmpty ? m.kind.toUpperCase() : parts.join(' · ');
  }
}

/// 16:9 宽屏「继续观看 / 下一集」剧照卡片（Infuse / Apple TV 横幅观影节奏）。
class ContinueWatchingCard extends StatefulWidget {
  const ContinueWatchingCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onQuickInfo,
    this.onSecondaryTapUp,
    this.onLongPress,
    this.badgeText,
    this.subtitleOverride,
  });

  final FiraMediaItem item;
  final VoidCallback onTap;
  final VoidCallback? onQuickInfo;
  final ValueChanged<Offset>? onSecondaryTapUp;
  final VoidCallback? onLongPress;
  final String? badgeText;
  final String? subtitleOverride;

  @override
  State<ContinueWatchingCard> createState() => _ContinueWatchingCardState();
}

class _ContinueWatchingCardState extends State<ContinueWatchingCard> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final animDuration = disableAnimations ? Duration.zero : FiraDurations.fast;
    final highlighted = (!isMobile && _hovered) || _focused;
    final targetScale = _pressed
        ? 0.97
        : (highlighted ? 1.03 : 1.0);
    final epTag =
        widget.badgeText ??
        (item.seasonNo != null && item.episodeNo != null
            ? 'S${item.seasonNo.toString().padLeft(2, '0')}E${item.episodeNo.toString().padLeft(2, '0')}'
            : null);

    final stillBadgeInset = FiraSpacing.xs + 2;

    Widget stillFrame = ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.stillCard),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _PosterArtwork(item: item, preferBackdrop: true),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  FiraPalette.oledBackground.withValues(alpha: 0.72),
                ],
              ),
            ),
          ),
          if (epTag != null)
            Positioned(
              top: stillBadgeInset,
              left: stillBadgeInset,
              child: FiraCinemaOverlayBadge(
                label: epTag,
                opacity: 0.80,
              ),
            ),
          if (!isMobile && widget.onQuickInfo != null)
            Positioned(
              bottom: stillBadgeInset + (item.progressFraction > 0 && !item.isWatched ? 4 : 0),
              right: stillBadgeInset,
              child: IgnorePointer(
                ignoring: !highlighted,
                child: AnimatedOpacity(
                  opacity: highlighted ? 1.0 : 0.0,
                  duration: animDuration,
                  curve: FiraSprings.fastEffectsCurve,
                  child: Tooltip(
                    message: FiraLocaleText.of(context, en: 'View Details', zhHans: '查看详情', zhHant: '查看詳情', ja: '詳細を見る'),
                    child: GestureDetector(
                      key: Key('cw_quick_info_btn_${item.id}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onQuickInfo,
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: FiraPalette.oledBackground.withValues(alpha: 0.78),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withValues(alpha: 0.24), width: 0.75),
                        ),
                        child: const Icon(Icons.info_outline_rounded, size: 16, color: FiraPalette.cinemaWhiteButton),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Center(
            child: AnimatedScale(
              scale: disableAnimations
                  ? 1.0
                  : (_pressed ? 0.92 : (highlighted ? 1.08 : 1.0)),
              duration: animDuration,
              curve: FiraSprings.fastSpatialCurve,
              child: AnimatedContainer(
                duration: animDuration,
                curve: FiraSprings.fastEffectsCurve,
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: highlighted
                      ? FiraPalette.cinemaWhiteButton
                      : FiraPalette.oledBackground.withValues(alpha: 0.65),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.25),
                    width: 0.75,
                  ),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: highlighted
                      ? FiraPalette.cinemaWhiteInk
                      : FiraPalette.cinemaWhiteButton,
                  size: 26,
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: AnimatedContainer(
              duration: animDuration,
              curve: FiraSprings.fastEffectsCurve,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(FiraRadius.stillCard),
                border: Border.all(
                  color: _focused
                      ? colors.accent
                      : highlighted
                      ? colors.accent.withValues(alpha: 0.62)
                      : (isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : colors.hairlineBorder),
                  width: _focused ? 2.5 : (highlighted ? 1.35 : 0.75),
                ),
              ),
            ),
          ),
          if (item.progressFraction > 0 && !item.isWatched)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: item.progressFraction,
                minHeight: 3,
                backgroundColor: Colors.white24,
                valueColor: AlwaysStoppedAnimation(colors.accent),
              ),
            ),
        ],
      ),
    );

    if (!isMobile || _focused || _pressed) {
      stillFrame = AnimatedScale(
        scale: disableAnimations ? 1.0 : targetScale,
        duration: animDuration,
        curve: FiraSprings.fastSpatialCurve,
        child: AnimatedContainer(
          duration: animDuration,
          curve: FiraSprings.fastEffectsCurve,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.stillCard),
            boxShadow: highlighted
                ? [
                    BoxShadow(
                      color: (isDark
                              ? FiraPalette.oledBackground
                              : colors.glassShadow)
                          .withValues(alpha: isDark ? 0.42 : 0.22),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : const [],
          ),
          child: stillFrame,
        ),
      );
    }

    final body = SizedBox(
      width: FiraSizes.stillCardWidth,
      child: Focus(
        onFocusChange: (hasFocus) {
          if (_focused != hasFocus) setState(() => _focused = hasFocus);
          if (hasFocus) {
            _scrollCardIntoViewOnFocus(context, () => mounted);
          }
        },
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent && _isCardActivateKey(event.logicalKey)) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.contextMenu &&
              widget.onLongPress != null) {
            widget.onLongPress!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          onTap: widget.onTap,
          onSecondaryTapUp: widget.onSecondaryTapUp != null
              ? (details) => widget.onSecondaryTapUp!(details.globalPosition)
              : null,
          onLongPress: widget.onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(aspectRatio: 16 / 9, child: stillFrame),
              const SizedBox(height: FiraSpacing.sm),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (widget.subtitleOverride != null) ...[
                const SizedBox(height: 2),
                Text(
                  widget.subtitleOverride!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? body
          : MouseRegion(
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() {
                _hovered = false;
                _pressed = false;
              }),
              cursor: SystemMouseCursors.click,
              child: body,
            ),
    );
  }
}

class _PosterArtwork extends StatefulWidget {
  const _PosterArtwork({
    required this.item,
    this.preferBackdrop = false,
    this.posterWidth,
    this.posterHeight,
  });

  final FiraMediaItem item;
  final bool preferBackdrop;
  final int? posterWidth;
  final int? posterHeight;

  @override
  State<_PosterArtwork> createState() => _PosterArtworkState();
}

class _PosterArtworkState extends State<_PosterArtwork> {
  int? _decodedWidth;
  int? _decodedHeight;
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  String _resolvedPath = '';

  String _effectivePath() {
    final path = widget.preferBackdrop
        ? (widget.item.backdropPath ?? widget.item.posterPath)
        : (widget.item.posterPath ?? widget.item.backdropPath);
    return path?.trim() ?? '';
  }

  void _detachListener() {
    if (_imageStream != null && _imageListener != null) {
      _imageStream!.removeListener(_imageListener!);
    }
    _imageStream = null;
    _imageListener = null;
  }

  void _maybeListenImageDimensions(ImageProvider provider, String path) {
    if (widget.preferBackdrop ||
        (widget.posterWidth != null &&
            widget.posterHeight != null &&
            widget.posterWidth! > 0 &&
            widget.posterHeight! > 0)) {
      _detachListener();
      return;
    }
    if (_resolvedPath == path && _imageStream != null) return;
    _detachListener();
    _resolvedPath = path;
    _decodedWidth = null;
    _decodedHeight = null;
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        final w = info.image.width;
        final h = info.image.height;
        if (!mounted || (_decodedWidth == w && _decodedHeight == h)) return;
        setState(() {
          _decodedWidth = w;
          _decodedHeight = h;
        });
      },
      onError: (_, _) {},
    );
    _imageStream = stream;
    _imageListener = listener;
    stream.addListener(listener);
  }

  @override
  void didUpdateWidget(covariant _PosterArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPath = _effectivePath();
    if (nextPath != _resolvedPath ||
        oldWidget.preferBackdrop != widget.preferBackdrop ||
        oldWidget.posterWidth != widget.posterWidth ||
        oldWidget.posterHeight != widget.posterHeight) {
      _detachListener();
      _resolvedPath = '';
      _decodedWidth = null;
      _decodedHeight = null;
    }
  }

  @override
  void dispose() {
    _detachListener();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = _effectivePath();
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final cacheW = widget.preferBackdrop
        ? (isMobile ? 480 : 600)
        : (isMobile ? 320 : 360);
    // Use FilterQuality.low on dense poster cards to skip mipmap GPU allocations.
    const quality = FilterQuality.low;

    final BoxFit fit = widget.preferBackdrop
        ? BoxFit.cover
        : choosePosterBoxFit(
            width: widget.posterWidth ?? _decodedWidth,
            height: widget.posterHeight ?? _decodedHeight,
          );

    Widget wrapWithBackdrop(Widget image) {
      if (fit != BoxFit.contain) return image;
      return ColoredBox(
        color: context.firaColors.surfaceElevated,
        child: image,
      );
    }

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final provider = ResizeImage.resizeIfNeeded(
        cacheW,
        null,
        NetworkImage(trimmed),
      );
      _maybeListenImageDimensions(provider, trimmed);
      return wrapWithBackdrop(
        Image(
          image: provider,
          fit: fit,
          gaplessPlayback: true,
          filterQuality: quality,
          errorBuilder: (_, _, _) => _buildPlaceholder(),
        ),
      );
    }
    if (trimmed.isNotEmpty) {
      final provider = ResizeImage.resizeIfNeeded(
        cacheW,
        null,
        FileImage(File(trimmed)),
      );
      _maybeListenImageDimensions(provider, trimmed);
      return wrapWithBackdrop(
        Image(
          image: provider,
          fit: fit,
          gaplessPlayback: true,
          filterQuality: quality,
          errorBuilder: (_, _, _) => _buildPlaceholder(),
        ),
      );
    }
    _detachListener();
    return _buildPlaceholder();
  }

  Widget _buildPlaceholder() {
    final item = widget.item;
    final hash = item.title.hashCode.abs();
    final hueShift = (hash % 36) - 18;
    final top = HSLColor.fromAHSL(
      1,
      (236 + hueShift) % 360,
      0.22,
      0.11,
    ).toColor();
    final bottom = HSLColor.fromAHSL(
      1,
      (20 + (hueShift ~/ 2)) % 360,
      0.38,
      0.16,
    ).toColor();

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
      ),
      child: widget.preferBackdrop
          ? const SizedBox.expand()
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Text(
                  item.title,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: FiraPalette.cinemaWhiteButton.withValues(
                      alpha: 0.72,
                    ),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
    );
  }
}
