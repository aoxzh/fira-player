// Rich local NFO / Emby metadata widgets for Media Detail:
// - `MediaDetailClearlogoOrTitle`: renders `local_clearlogo` with graceful fallback to text title
// - `MediaDetailMetadataLockedBadge`: compact lock indicator when `lock_data == true`
// - `MediaDetailSeasonHeaderCard`: active season poster, custom title & overview card

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_media_extra_metadata.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'media_detail_hero.dart';

/// Builds a concise label for a season chip, incorporating custom `season.nfo`
/// title when it adds information beyond the generic "Season N" label.
String formatSeasonChipLabel(
  int seasonNo,
  FiraSeasonExtraMetadata? meta,
  AppLocalizations l10n,
) {
  final base = seasonNo == 0
      ? l10n.mediaDetailSpecials
      : l10n.mediaDetailSeasonNumber(seasonNo);
  final customTitle = meta?.title?.trim();
  if (customTitle == null || customTitle.isEmpty) return base;
  if (customTitle.toLowerCase() == base.toLowerCase()) return base;
  if (RegExp('^(season|s)\\s*0*$seasonNo\\b', caseSensitive: false)
          .hasMatch(customTitle) ||
      customTitle.contains('第$seasonNo季') ||
      customTitle.contains('第 $seasonNo 季')) {
    return customTitle;
  }
  return '$base · $customTitle';
}

/// Renders `local_clearlogo` artwork in the Media Detail hero header with
/// automatic fallback to styled title text when unavailable or unreadable.
class MediaDetailClearlogoOrTitle extends StatelessWidget {
  const MediaDetailClearlogoOrTitle({
    super.key,
    required this.title,
    required this.clearlogoPath,
    required this.compactTitle,
    required this.titleStyle,
  });

  final String title;
  final String? clearlogoPath;
  final bool compactTitle;
  final TextStyle? titleStyle;

  Widget _buildTextFallback() => Text(
    title,
    key: const Key('media_detail_title_text'),
    maxLines: compactTitle ? 2 : 3,
    overflow: TextOverflow.ellipsis,
    style: titleStyle,
  );

  @override
  Widget build(BuildContext context) {
    final trimmed = clearlogoPath?.trim() ?? '';
    if (trimmed.isEmpty) return _buildTextFallback();

    final maxH = compactTitle ? 48.0 : 72.0;
    final maxW = compactTitle ? 240.0 : 380.0;
    final cacheW = compactTitle ? 480 : 760;
    final isHttp =
        trimmed.startsWith('http://') || trimmed.startsWith('https://');

    final image = isHttp
        ? Image.network(
            trimmed,
            key: const Key('media_detail_clearlogo_image'),
            fit: BoxFit.contain,
            alignment: Alignment.centerLeft,
            cacheWidth: cacheW,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _buildTextFallback(),
          )
        : Image.file(
            File(trimmed),
            key: const Key('media_detail_clearlogo_image'),
            fit: BoxFit.contain,
            alignment: Alignment.centerLeft,
            cacheWidth: cacheW,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _buildTextFallback(),
          );

    return Semantics(
      label: title,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH, maxWidth: maxW),
        child: image,
      ),
    );
  }
}

/// Subtle lock indicator badge shown when local NFO sets `<lockdata>true</lockdata>`.
class MediaDetailMetadataLockedBadge extends StatelessWidget {
  const MediaDetailMetadataLockedBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Tooltip(
      message: l10n.mediaDetailMetadataLockedHint,
      child: FiraMetaTag(
        key: const Key('media_detail_lock_data_badge'),
        label: l10n.mediaDetailMetadataLocked,
        icon: Icons.lock_outline_rounded,
        tone: FiraMetaTagTone.accent,
      ),
    );
  }
}

/// Displays active season poster (`season_posters[s]`), custom `season.nfo`
/// title, year/premiered date, and overview directly below the season chip bar.
class MediaDetailSeasonHeaderCard extends StatefulWidget {
  const MediaDetailSeasonHeaderCard({
    super.key,
    required this.seasonMeta,
    required this.fallbackTitle,
  });

  final FiraSeasonExtraMetadata seasonMeta;
  final String fallbackTitle;

  @override
  State<MediaDetailSeasonHeaderCard> createState() =>
      _MediaDetailSeasonHeaderCardState();
}

class _MediaDetailSeasonHeaderCardState
    extends State<MediaDetailSeasonHeaderCard> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant MediaDetailSeasonHeaderCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seasonMeta.seasonNo != widget.seasonMeta.seasonNo) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = widget.seasonMeta;
    if (!meta.hasDisplayContent) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final hasPoster =
        meta.posterPath != null && meta.posterPath!.trim().isNotEmpty;
    final title = (meta.title != null && meta.title!.trim().isNotEmpty)
        ? meta.title!.trim()
        : widget.fallbackTitle;
    final overview = meta.overview?.trim();
    final hasOverview = overview != null && overview.isNotEmpty;
    final canExpand = hasOverview && (overview.length > 140 || overview.contains('\n'));
    final metaLineParts = <String>[
      if (meta.premiered != null && meta.premiered!.trim().isNotEmpty)
        meta.premiered!.trim()
      else if (meta.year != null)
        '${meta.year}',
    ];

    return FiraSurfaceCard(
      key: Key('media_detail_season_header_${meta.seasonNo}'),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasPoster) ...[
            ClipRRect(
              key: Key('media_detail_season_poster_${meta.seasonNo}'),
              borderRadius: BorderRadius.circular(FiraRadius.control),
              child: SizedBox(
                width: 64,
                height: 96,
                child: MediaDetailArtwork(
                  path: meta.posterPath,
                  seed: title,
                  isBackdrop: false,
                ),
              ),
            ),
            const SizedBox(width: FiraSpacing.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      key: Key('media_detail_season_title_${meta.seasonNo}'),
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (metaLineParts.isNotEmpty)
                      Text(
                        metaLineParts.join(' · '),
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                if (hasOverview) ...[
                  const SizedBox(height: FiraSpacing.xs),
                  Text(
                    overview,
                    key: Key('media_detail_season_overview_${meta.seasonNo}'),
                    maxLines: _expanded ? null : 3,
                    overflow:
                        _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  if (canExpand)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            vertical: FiraSpacing.xxs,
                          ),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => setState(() => _expanded = !_expanded),
                        child: Text(
                          _expanded
                              ? l10n.mediaDetailShowLess
                              : l10n.mediaDetailShowMore,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
