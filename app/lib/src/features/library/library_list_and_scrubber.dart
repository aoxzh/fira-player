// Library List View row, vertical A-Z jump scrubber, and Grid Density / View Mode switcher.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'library_state.dart';
import 'media_detail_hero.dart';

/// Fixed height used for [LibraryListTile] rows so A-Z jump offsets are exact.
const double kLibraryListTileExtent = 116.0;

/// Alphabet buckets shown in the right-edge A-Z jump scrubber.
const List<String> kAlphabetScrubberLetters = <String>[
  '#',
  'A',
  'B',
  'C',
  'D',
  'E',
  'F',
  'G',
  'H',
  'I',
  'J',
  'K',
  'L',
  'M',
  'N',
  'O',
  'P',
  'Q',
  'R',
  'S',
  'T',
  'U',
  'V',
  'W',
  'X',
  'Y',
  'Z',
];

/// Normalizes [title] to its scrubber bucket (`'A'`..`'Z'` or `'#'`).
String alphabetBucketForTitle(String title) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) return '#';
  final first = trimmed[0].toUpperCase();
  final code = first.codeUnitAt(0);
  if (code >= 65 && code <= 90) return first;
  return '#';
}

/// Finds the first index in [items] matching [letter] (or nearest valid neighbor).
int findAlphabetJumpIndex(
  List<FiraMediaItem> items,
  String letter, {
  required bool ascending,
}) {
  if (items.isEmpty) return 0;
  final exact = items.indexWhere(
    (item) => alphabetBucketForTitle(item.title) == letter,
  );
  if (exact >= 0) return exact;
  final targetPos = kAlphabetScrubberLetters.indexOf(letter);
  if (targetPos < 0) return 0;

  if (ascending) {
    for (var i = 0; i < items.length; i++) {
      final b = kAlphabetScrubberLetters.indexOf(
        alphabetBucketForTitle(items[i].title),
      );
      if (b >= targetPos) return i;
    }
    return items.length - 1;
  } else {
    for (var i = 0; i < items.length; i++) {
      final b = kAlphabetScrubberLetters.indexOf(
        alphabetBucketForTitle(items[i].title),
      );
      if (b <= targetPos) return i;
    }
    return items.length - 1;
  }
}

/// Crisp List View row displaying mini poster, title, year, rating, tech badges,
/// watched state, and overview snippet.
class LibraryListTile extends StatefulWidget {
  const LibraryListTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onSecondaryTapUp,
    this.onLongPress,
  });

  final FiraMediaItem item;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onSecondaryTapUp;
  final VoidCallback? onLongPress;

  @override
  State<LibraryListTile> createState() => _LibraryListTileState();
}

class _LibraryListTileState extends State<LibraryListTile> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final highlighted = _focused || _hovered;

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
      child: Focus(
        onFocusChange: (hasFocus) {
          if (_focused != hasFocus) setState(() => _focused = hasFocus);
          if (hasFocus) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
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
        },
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.space)) {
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
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onSecondaryTapUp: widget.onSecondaryTapUp != null
                ? (d) => widget.onSecondaryTapUp!(d.globalPosition)
                : null,
            child: Material(
              color: highlighted
                  ? colors.surfaceElevated
                  : colors.surfaceVariant.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(FiraRadius.md),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key('library_list_item_${item.id}'),
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(FiraRadius.md),
                    border: Border.all(
                      color: _focused
                          ? colors.accent
                          : highlighted
                          ? colors.accent.withValues(alpha: 0.45)
                          : colors.hairlineBorder,
                      width: _focused ? 1.6 : 0.85,
                    ),
                  ),
                  padding: const EdgeInsets.all(FiraSpacing.sm),
                  child: Row(
                    children: [
                      _MiniPoster(item: item),
                      const SizedBox(width: FiraSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (item.isFavorite)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: FiraSpacing.xs,
                                    ),
                                    child: Icon(
                                      Icons.favorite_rounded,
                                      size: 15,
                                      color: colors.danger,
                                    ),
                                  ),
                                if (item.isWatched)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: FiraSpacing.xs,
                                    ),
                                    child: Icon(
                                      Icons.check_circle_rounded,
                                      size: 16,
                                      color: colors.flameGold,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Wrap(
                              spacing: FiraSpacing.xs + 2,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (item.year != null)
                                  Text(
                                    '${item.year}',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                if (item.rating != null && item.rating! > 0)
                                  Text(
                                    '★ ${item.rating!.toStringAsFixed(1)}',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.flameGold,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                if (item.durationMs > 0)
                                  Text(
                                    formatMediaRuntime(
                                      item.durationMs,
                                      l10n: AppLocalizations.of(context),
                                    ),
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  )
                                else if ((item.kind == 'series' ||
                                        item.kind == 'anime') &&
                                    item.childCount > 0)
                                  Text(
                                    '${item.childCount} EP',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                if (item.resolutionBadge != null)
                                  TechBadge(
                                    label: item.resolutionBadge!,
                                    tone: TechBadgeTone.cyan,
                                  ),
                                if (item.hdrBadge != null)
                                  TechBadge(
                                    label: item.hdrBadge!,
                                    tone: TechBadgeTone.gold,
                                  ),
                                if (item.videoCodec != null &&
                                    item.videoCodec!.isNotEmpty)
                                  TechBadge(
                                    label: item.videoCodec!.toUpperCase(),
                                  ),
                              ],
                            ),
                            if (item.overview != null &&
                                item.overview!.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                item.overview!.trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  height: 1.32,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _MiniPoster extends StatelessWidget {
  const _MiniPoster({required this.item});

  final FiraMediaItem item;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final path = (item.posterPath ?? item.backdropPath)?.trim() ?? '';
    Widget art;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      art = Image.network(
        path,
        fit: BoxFit.cover,
        cacheWidth: 160,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => _placeholder(colors),
      );
    } else if (path.isNotEmpty) {
      art = Image.file(
        File(path),
        fit: BoxFit.cover,
        cacheWidth: 160,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => _placeholder(colors),
      );
    } else {
      art = _placeholder(colors);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.sm),
      child: SizedBox(
        width: 58,
        height: 88,
        child: Stack(
          fit: StackFit.expand,
          children: [
            art,
            if (item.progressFraction > 0 && !item.isWatched)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  value: item.progressFraction,
                  minHeight: 3,
                  backgroundColor: Colors.black54,
                  valueColor: AlwaysStoppedAnimation(colors.accent),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(FiraColors colors) => DecoratedBox(
    decoration: BoxDecoration(color: colors.surfaceElevated),
    child: Icon(
      item.kind == 'series' || item.kind == 'anime'
          ? Icons.tv_rounded
          : Icons.movie_rounded,
      color: colors.onSurfaceVariant,
      size: 22,
    ),
  );
}

/// Subtle vertical A–Z jump scrubber placed on the right edge when sorted by Title.
class LibraryAlphabetScrubber extends StatefulWidget {
  const LibraryAlphabetScrubber({
    super.key,
    required this.availableBuckets,
    required this.onSelectLetter,
  });

  final Set<String> availableBuckets;
  final ValueChanged<String> onSelectLetter;

  @override
  State<LibraryAlphabetScrubber> createState() =>
      _LibraryAlphabetScrubberState();
}

class _LibraryAlphabetScrubberState extends State<LibraryAlphabetScrubber> {
  String? _activeLetter;

  void _handleLocalDy(double dy, double height) {
    if (height <= 0) return;
    final idx = ((dy / height) * kAlphabetScrubberLetters.length)
        .floor()
        .clamp(0, kAlphabetScrubberLetters.length - 1);
    final letter = kAlphabetScrubberLetters[idx];
    if (_activeLetter != letter) {
      setState(() => _activeLetter = letter);
      widget.onSelectLetter(letter);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (_activeLetter != null)
          Container(
            margin: const EdgeInsets.only(right: FiraSpacing.sm),
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: colors.accent,
              borderRadius: BorderRadius.circular(FiraRadius.pill),
              boxShadow: [
                BoxShadow(
                  color: FiraPalette.oledBackground.withValues(alpha: 0.45),
                  blurRadius: 12,
                ),
              ],
            ),
            child: Text(
              _activeLetter!,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 15,
              ),
            ),
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            final maxHeight = constraints.maxHeight.isFinite
                ? constraints.maxHeight.clamp(160.0, 440.0)
                : 360.0;
            return GestureDetector(
              key: const Key('library_az_scrubber'),
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: (d) =>
                  _handleLocalDy(d.localPosition.dy, maxHeight),
              onVerticalDragUpdate: (d) =>
                  _handleLocalDy(d.localPosition.dy, maxHeight),
              onVerticalDragEnd: (_) => setState(() => _activeLetter = null),
              onVerticalDragCancel: () => setState(() => _activeLetter = null),
              child: Container(
                width: 24,
                height: maxHeight,
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                  border: Border.all(
                    color: colors.hairlineBorder.withValues(alpha: 0.7),
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final letter in kAlphabetScrubberLetters)
                      Expanded(
                        child: GestureDetector(
                          key: Key('library_az_$letter'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            setState(() => _activeLetter = letter);
                            widget.onSelectLetter(letter);
                            Future<void>.delayed(
                              const Duration(milliseconds: 450),
                              () {
                                if (mounted && _activeLetter == letter) {
                                  setState(() => _activeLetter = null);
                                }
                              },
                            );
                          },
                          child: Center(
                            child: Text(
                              letter,
                              style: TextStyle(
                                fontSize: 9.5,
                                height: 1.0,
                                fontWeight: _activeLetter == letter
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: _activeLetter == letter
                                    ? colors.accent
                                    : widget.availableBuckets.contains(letter)
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant.withValues(
                                        alpha: 0.45,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Grid density preset switcher pill.
class LibraryDensitySwitcher extends StatelessWidget {
  const LibraryDensitySwitcher({
    super.key,
    required this.density,
    required this.compact,
    required this.onChanged,
  });

  final LibraryGridDensity density;
  final bool compact;
  final ValueChanged<LibraryGridDensity> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return DecoratedBox(
      key: const Key('library_density_switcher'),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        border: Border.all(color: colors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.xxs),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final preset in LibraryGridDensity.values)
              Tooltip(
                message: preset.localizedLabel(l10n),
                child: Material(
                  color: preset == density
                      ? colors.accentSoft
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                  child: InkWell(
                    key: Key('library_density_${preset.settingValue}'),
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    onTap: () => onChanged(preset),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact
                            ? FiraSpacing.sm
                            : FiraSpacing.sm + 2,
                        vertical: FiraSpacing.xs + 1,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            preset.icon,
                            size: 15,
                            color: preset == density
                                ? colors.accent
                                : colors.onSurfaceVariant,
                          ),
                          if (!compact) ...[
                            const SizedBox(width: FiraSpacing.xs),
                            Text(
                              preset.localizedLabel(l10n),
                              style: textTheme.labelSmall?.copyWith(
                                fontWeight: preset == density
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: preset == density
                                    ? colors.accent
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
