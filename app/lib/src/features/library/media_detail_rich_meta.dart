// Rich metadata & watch-progress presentation widgets for MediaDetailPage
// surfacing already-parsed Rust `FiraMediaExtraMetadata` fields
// (`contentRating`/`mpaa`, `tagline`, `studios`, `setName`, `premiered`, `tags`)
// plus an Infuse/FNTV-style inline watch progress bar above the Resume CTA.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_media_extra_metadata.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../home/home_hero_extras.dart';

/// Returns `true` when [extra] has any rich overview metadata fields
/// (`tagline`, `setName`, `studios`, `premiered`, or `tags`) to surface even
/// when the plot synopsis itself is empty.
bool hasMediaDetailRichOverviewMetadata(FiraMediaExtraMetadata extra) =>
    (extra.tagline?.trim().isNotEmpty ?? false) ||
    (extra.setName?.trim().isNotEmpty ?? false) ||
    extra.studios.any((s) => s.trim().isNotEmpty) ||
    (extra.premiered?.trim().isNotEmpty ?? false) ||
    extra.tags.any((t) => t.trim().isNotEmpty);

/// Compact bordered content-rating pill (`PG-13`, `TV-MA`, `R`, `16+`) placed
/// inline in [MediaDetailHeaderMeta]'s text metadata row (not counted as a tech badge).
class MediaDetailContentRatingPill extends StatelessWidget {
  const MediaDetailContentRatingPill({super.key, required this.rating});

  final String rating;

  @override
  Widget build(BuildContext context) {
    final clean = rating.trim();
    if (clean.isEmpty) return const SizedBox.shrink();
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      key: const Key('media_detail_content_rating_pill'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: isDark
            ? colors.surfaceVariant.withValues(alpha: 0.65)
            : colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(
          color: colors.onSurfaceVariant.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      child: Text(
        clean.toUpperCase(),
        style: TextStyle(
          color: colors.onSurface,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          height: 1.2,
        ),
      ),
    );
  }
}

/// Inline watch progress bar & remaining-time strip shown above/near the
/// primary Play/Resume CTA when the primary item is mid-watch.
class MediaDetailResumeProgressStrip extends StatelessWidget {
  const MediaDetailResumeProgressStrip({
    super.key,
    required this.item,
    this.isSeries = false,
    this.summaryId,
  });

  final FiraMediaItem item;
  final bool isSeries;
  final int? summaryId;

  @override
  Widget build(BuildContext context) {
    if (item.positionMs <= 0 || item.isWatched || item.durationMs <= 0) {
      return const SizedBox.shrink();
    }
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final frac = item.progressFraction.clamp(0.0, 1.0);
    final pct = (frac * 100).round().clamp(1, 99);
    final remaining = formatRemainingPlaybackLabel(item, locale);
    final epTag = isSeries && summaryId != null && item.id != summaryId
        ? 'S${(item.seasonNo ?? 1).toString().padLeft(2, '0')}E${(item.episodeNo ?? 1).toString().padLeft(2, '0')}'
        : null;

    final labelParts = <String>[
      ?epTag,
      ?remaining,
      '$pct%',
    ];

    return ConstrainedBox(
      key: const Key('media_detail_resume_progress'),
      constraints: const BoxConstraints(maxWidth: 360),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(FiraRadius.pill),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: 4.5,
              backgroundColor: colors.onSurface.withValues(alpha: 0.16),
              valueColor: AlwaysStoppedAnimation(colors.accent),
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          Text(
            labelParts.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Italic cinematic tagline displayed cleanly above the overview paragraph.
class MediaDetailTaglineText extends StatelessWidget {
  const MediaDetailTaglineText({super.key, required this.tagline});

  final String tagline;

  @override
  Widget build(BuildContext context) {
    final clean = tagline.trim();
    if (clean.isEmpty) return const SizedBox.shrink();
    final colors = context.firaColors;
    return Padding(
      key: const Key('media_detail_tagline'),
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs + 2),
      child: Text(
        '“$clean”',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: colors.onSurface.withValues(alpha: 0.88),
          fontStyle: FontStyle.italic,
          fontWeight: FontWeight.w500,
          height: 1.45,
        ),
      ),
    );
  }
}

/// Calm neutral metadata strip surfacing franchise/set, studios, premiered date,
/// and top NFO tags from [FiraMediaExtraMetadata].
class MediaDetailStudiosAndSetRow extends StatelessWidget {
  const MediaDetailStudiosAndSetRow({
    super.key,
    required this.extraMetadata,
  });

  final FiraMediaExtraMetadata extraMetadata;

  @override
  Widget build(BuildContext context) {
    final setName = extraMetadata.setName?.trim();
    final studios = extraMetadata.studios
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .take(3)
        .toList(growable: false);
    final premiered = extraMetadata.premiered?.trim();
    final tags = extraMetadata.tags
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .take(4)
        .toList(growable: false);

    final hasContent =
        (setName != null && setName.isNotEmpty) ||
        studios.isNotEmpty ||
        (premiered != null && premiered.isNotEmpty) ||
        tags.isNotEmpty;
    if (!hasContent) return const SizedBox.shrink();

    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      key: const Key('media_detail_studios_set_row'),
      padding: const EdgeInsets.only(top: FiraSpacing.sm),
      child: Wrap(
        spacing: FiraSpacing.xs + 2,
        runSpacing: FiraSpacing.xs + 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (setName != null && setName.isNotEmpty)
            FiraMetaTag(
              key: const Key('media_detail_set_tag'),
              icon: Icons.collections_bookmark_outlined,
              label: setName,
            ),
          for (final studio in studios)
            FiraMetaTag(
              icon: Icons.apartment_rounded,
              label: studio,
            ),
          if (premiered != null && premiered.isNotEmpty)
            FiraMetaTag(
              icon: Icons.calendar_today_rounded,
              label: FiraLocaleText.of(
                context,
                en: 'Premiered $premiered',
                zhHans: '首映 $premiered',
                zhHant: '首映 $premiered',
                ja: '公開 $premiered',
              ),
            ),
          for (final tag in tags)
            Text(
              '#$tag',
              style: textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
        ],
      ),
    );
  }
}
