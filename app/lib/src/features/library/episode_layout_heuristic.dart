// Adaptive visual-width layout heuristic for season episode pickers.
// Counts CJK / fullwidth code points as width 2 and ASCII / narrow characters as width 1
// so long-title seasons automatically switch to readable 1–2 column multi-line cards
// instead of truncating every title behind ellipsis.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';

/// Layout strategy chosen for a season's episode list.
enum EpisodeAdaptiveLayoutMode {
  /// Purely numeric or ultra-short titles suited to compact numbered tiles.
  compactNumberGrid,

  /// Standard 16:9 still cards (up to 3 columns on wide viewports).
  standardCards,

  /// Long descriptive titles rendered in 1–2 column multi-line full-title cards.
  wideTitleCards,
}

/// Result of analyzing episode title visual widths for a season.
class EpisodeLayoutPlan {
  const EpisodeLayoutPlan({
    required this.mode,
    required this.maxVisualWidth,
    required this.p75VisualWidth,
    required this.hasLongTitles,
  });

  final EpisodeAdaptiveLayoutMode mode;
  final int maxVisualWidth;
  final int p75VisualWidth;
  final bool hasLongTitles;

  /// Number of title lines recommended for episode cards under this plan.
  int get recommendedTitleMaxLines => switch (mode) {
    EpisodeAdaptiveLayoutMode.wideTitleCards => 3,
    EpisodeAdaptiveLayoutMode.standardCards => 2,
    EpisodeAdaptiveLayoutMode.compactNumberGrid => 1,
  };

  /// Computes responsive column count given available [maxWidth].
  int recommendedColumns(double maxWidth, {bool isTv = false}) {
    return switch (mode) {
      EpisodeAdaptiveLayoutMode.wideTitleCards =>
        maxWidth >= (isTv ? 760 : 680) ? 2 : 1,
      EpisodeAdaptiveLayoutMode.standardCards =>
        maxWidth >= 1080 ? 3 : (maxWidth >= 600 ? 2 : 1),
      EpisodeAdaptiveLayoutMode.compactNumberGrid =>
        (maxWidth / (isTv ? 96.0 : 76.0)).floor().clamp(3, 12),
    };
  }

  /// Computes responsive column count specifically for full 16:9 episode cards
  /// so [EpisodeAdaptiveLayoutMode.compactNumberGrid] seasons never crush
  /// thumbnail cards into >3 columns.
  int recommendedCardColumns(double maxWidth, {bool isTv = false}) {
    if (mode == EpisodeAdaptiveLayoutMode.wideTitleCards) {
      return maxWidth >= (isTv ? 760 : 680) ? 2 : 1;
    }
    return maxWidth >= 1080 ? 3 : (maxWidth >= 600 ? 2 : 1);
  }
}

/// Threshold above which the 75th-percentile title triggers wide multi-line cards.
const int kLongTitleP75WidthThreshold = 36;

/// Legacy threshold constant retained for callers inspecting single-title width.
const int kLongTitleMaxWidthThreshold = 56;

/// Computes visual column width of [text] using East Asian width rules:
/// CJK / Hangul / Hiragana / Katakana / fullwidth = 2, ASCII / narrow = 1.
int computeVisualTextWidth(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  var width = 0;
  for (final rune in trimmed.runes) {
    width += _isWideRune(rune) ? 2 : 1;
  }
  return width;
}

bool _isWideRune(int r) {
  // Hangul Jamo
  if (r >= 0x1100 && r <= 0x115F) return true;
  // CJK Radicals, Symbols, Hiragana, Katakana, Bopomofo, Unified Ideographs
  if (r >= 0x2E80 && r <= 0xA4CF) return true;
  // Hangul Syllables
  if (r >= 0xAC00 && r <= 0xD7A3) return true;
  // CJK Compatibility Ideographs
  if (r >= 0xF900 && r <= 0xFAFF) return true;
  // Vertical forms & CJK Compatibility Forms
  if (r >= 0xFE10 && r <= 0xFE6F) return true;
  // Fullwidth Forms
  if (r >= 0xFF00 && r <= 0xFF60) return true;
  if (r >= 0xFFE0 && r <= 0xFFE6) return true;
  // CJK Unified Ideographs Extensions B–I
  if (r >= 0x20000 && r <= 0x323AF) return true;
  return false;
}

final RegExp _numericOnlyEpisodeTitle = RegExp(
  r'^(?:s\d{1,3}[\s._-]*e\d{1,4}|e(?:p(?:isode)?)?[\s._-]*\d{1,4}|第\s*\d{1,4}\s*[集话話期回]|\d{1,4})$',
  caseSensitive: false,
);

/// Pure analyzer operating directly on episode title strings.
EpisodeLayoutPlan analyzeEpisodeTitleStrings(List<String> titles) {
  if (titles.isEmpty) {
    return const EpisodeLayoutPlan(
      mode: EpisodeAdaptiveLayoutMode.standardCards,
      maxVisualWidth: 0,
      p75VisualWidth: 0,
      hasLongTitles: false,
    );
  }

  final widths = <int>[];
  var numericCount = 0;
  for (final raw in titles) {
    final trimmed = raw.trim();
    widths.add(computeVisualTextWidth(trimmed));
    if (trimmed.isEmpty || _numericOnlyEpisodeTitle.hasMatch(trimmed)) {
      numericCount++;
    }
  }
  widths.sort();
  final maxW = widths.last;
  final p75Index = ((widths.length - 1) * 0.75).round();
  final p75W = widths[p75Index];

  // Require the 75th-percentile title width to cross the threshold so a single
  // moderately long episode title never drops 16:9 stills for the whole season.
  final hasLongTitles = p75W >= kLongTitleP75WidthThreshold;

  if (hasLongTitles) {
    return EpisodeLayoutPlan(
      mode: EpisodeAdaptiveLayoutMode.wideTitleCards,
      maxVisualWidth: maxW,
      p75VisualWidth: p75W,
      hasLongTitles: true,
    );
  }

  final mostlyNumeric = numericCount * 4 >= titles.length * 3 && maxW <= 12;
  if (mostlyNumeric) {
    return EpisodeLayoutPlan(
      mode: EpisodeAdaptiveLayoutMode.compactNumberGrid,
      maxVisualWidth: maxW,
      p75VisualWidth: p75W,
      hasLongTitles: false,
    );
  }

  return EpisodeLayoutPlan(
    mode: EpisodeAdaptiveLayoutMode.standardCards,
    maxVisualWidth: maxW,
    p75VisualWidth: p75W,
    hasLongTitles: false,
  );
}

/// Convenience analyzer for [FiraMediaItem] episode lists.
EpisodeLayoutPlan analyzeEpisodeTitleLayout(List<FiraMediaItem> episodes) {
  return analyzeEpisodeTitleStrings(
    episodes.map((e) => e.title).toList(growable: false),
  );
}

/// Wide multi-line episode card used automatically when episode titles are long.
class WideTitleEpisodeCard extends StatelessWidget {
  const WideTitleEpisodeCard({
    super.key,
    required this.episode,
    required this.fallbackIndex,
    required this.maxTitleLines,
    required this.isTv,
    required this.onTap,
    this.onToggleWatched,
    this.onSecondaryTapUp,
    this.onLongPress,
  });

  final FiraMediaItem episode;
  final int fallbackIndex;
  final int maxTitleLines;
  final bool isTv;
  final VoidCallback onTap;
  final VoidCallback? onToggleWatched;
  final ValueChanged<Offset>? onSecondaryTapUp;
  final VoidCallback? onLongPress;

  static String _watchedToggleLabel(Locale locale, {required bool isWatched}) {
    final lang = locale.languageCode.toLowerCase();
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    if (lang == 'ja') {
      return isWatched ? '未視聴にする' : '視聴済みにする';
    }
    if (lang == 'zh') {
      if (isHant) {
        return isWatched ? '標記為未看' : '標記為已看';
      }
      return isWatched ? '标记为未看' : '标记为已看';
    }
    return isWatched ? 'Mark Unwatched' : 'Mark Watched';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context);
    final epNo = episode.episodeNo ?? fallbackIndex;
    final seasonNo = episode.seasonNo;
    final epCode = 'E${epNo.toString().padLeft(2, '0')}';
    final epLabel = seasonNo != null
        ? 'S${seasonNo.toString().padLeft(2, '0')} · $epCode'
        : epCode;
    final progress = episode.progressFraction.clamp(0.0, 1.0);
    final inProgress = progress > 0.01 && !episode.isWatched;
    final watchedTooltip = _watchedToggleLabel(
      locale,
      isWatched: episode.isWatched,
    );

    return TvFocusableCard(
      key: Key('episode_wide_title_card_${episode.id}'),
      onActivate: onTap,
      onLongPress: onLongPress,
      borderRadius: FiraRadius.card,
      focusedScale: isTv ? 1.03 : 1.01,
      semanticLabel: '$epLabel ${episode.title}',
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: onSecondaryTapUp != null
            ? (d) => onSecondaryTapUp!(d.globalPosition)
            : null,
        child: Container(
          padding: const EdgeInsets.all(FiraSpacing.md),
          decoration: BoxDecoration(
            color: inProgress ? colors.accentSoft : colors.surfaceElevated,
            borderRadius: BorderRadius.circular(FiraRadius.card),
            border: Border.all(
              color: inProgress
                  ? colors.accent.withValues(alpha: 0.55)
                  : episode.isWatched
                  ? colors.flameGold.withValues(alpha: 0.35)
                  : colors.hairlineBorder,
              width: inProgress ? 1.1 : 0.75,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.xs + 2,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant,
                      borderRadius: BorderRadius.circular(FiraRadius.tag),
                    ),
                    child: Text(
                      epLabel,
                      style: textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: inProgress
                            ? colors.accent
                            : colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      episode.title,
                      maxLines: maxTitleLines,
                      overflow: TextOverflow.ellipsis,
                      style: (isTv ? textTheme.bodyMedium : textTheme.bodySmall)
                          ?.copyWith(
                            fontWeight: FontWeight.w600,
                            height: 1.32,
                            color: episode.isWatched
                                ? colors.onSurfaceVariant
                                : colors.onSurface,
                          ),
                    ),
                  ),
                  if (onToggleWatched != null) ...[
                    const SizedBox(width: FiraSpacing.xs),
                    ExcludeFocus(
                      excluding: isTv,
                      child: Semantics(
                        button: true,
                        toggled: episode.isWatched,
                        label: watchedTooltip,
                        child: Tooltip(
                          message: watchedTooltip,
                          child: SizedBox(
                            key: Key('wide_episode_toggle_watched_${episode.id}'),
                            width: FiraSizes.touchTargetMin,
                            height: FiraSizes.touchTargetMin,
                            child: InkResponse(
                              radius: 24,
                              canRequestFocus: !isTv,
                              onTap: onToggleWatched,
                              child: Center(
                                child: Icon(
                                  episode.isWatched
                                      ? Icons.check_circle_rounded
                                      : Icons.check_circle_outline_rounded,
                                  size: 20,
                                  color: episode.isWatched
                                      ? colors.flameGold
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (inProgress) ...[
                const SizedBox(height: FiraSpacing.xs + 2),
                ClipRRect(
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 3.0,
                    backgroundColor: colors.scrim,
                    valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
