// Visual helper widgets extracted from `online_anime_detail_page.dart` to keep
// every feature file concise (<= 850 lines) and modular.

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'bangumi_anime_enricher.dart';
import 'kazumi_rule_service.dart';

/// Prompts the user to open the episode page in an external browser or paste
/// a sniffed stream URL when automatic extraction fails.
Future<String?> showKazumiManualStreamFallbackDialog(
  BuildContext context, {
  required String pageUrl,
  String? diagnosticReason,
}) async {
  final l10n = AppLocalizations.of(context);
  final pasteCtrl = TextEditingController();
  final pasted = await showDialog<String?>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.animeManualPlayTitle),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              diagnosticReason != null
                  ? '$diagnosticReason\n${l10n.animeStreamFailed}'
                  : l10n.animeStreamFailed,
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                color: context.firaColors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
            OutlinedButton.icon(
              onPressed: () async {
                final ok = await openExternalUrl(pageUrl);
                if (!ok) {
                  await Clipboard.setData(ClipboardData(text: pageUrl));
                }
              },
              icon: const Icon(Icons.open_in_browser_rounded, size: 18),
              label: Text(l10n.animeOpenInBrowser),
            ),
            const SizedBox(height: FiraSpacing.md),
            TextField(
              controller: pasteCtrl,
              decoration: InputDecoration(
                labelText: l10n.animePasteStreamUrl,
                hintText: l10n.animePasteStreamHint,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(l10n.serverCancel),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(ctx).pop(pasteCtrl.text.trim()),
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: Text(l10n.actionPlay),
        ),
      ],
    ),
  );
  pasteCtrl.dispose();
  return pasted;
}

class AnimeDetailPosterCover extends StatelessWidget {
  const AnimeDetailPosterCover({super.key, required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final hasUrl = url != null && url!.trim().isNotEmpty;
    return Container(
      width: 108,
      height: 162,
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 0.75,
        ),
        boxShadow: [
          BoxShadow(
            color: FiraPalette.oledBackground.withValues(alpha: 0.42),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        child: hasUrl
            ? Image.network(
                url!,
                width: 108,
                height: 162,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.low,
                cacheWidth: 320,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    color: colors.onSurfaceVariant,
                    size: 32,
                  ),
                ),
              )
            : Center(
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: colors.onSurfaceVariant,
                  size: 32,
                ),
              ),
      ),
    );
  }
}

class AnimeEnrichedEpisodeTile extends StatefulWidget {
  const AnimeEnrichedEpisodeTile({
    super.key,
    required this.episode,
    required this.meta,
    required this.isLastWatched,
    required this.disabled,
    required this.onTap,
  });

  final KazumiEpisode episode;
  final BangumiEpisodeMeta? meta;
  final bool isLastWatched;
  final bool disabled;
  final VoidCallback onTap;

  @override
  State<AnimeEnrichedEpisodeTile> createState() =>
      _AnimeEnrichedEpisodeTileState();
}

class _AnimeEnrichedEpisodeTileState extends State<AnimeEnrichedEpisodeTile> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final dur = disableAnimations ? Duration.zero : FiraDurations.fast;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final highlighted = !isMobile && _hovered && !widget.disabled;
    final scale = disableAnimations
        ? 1.0
        : (_pressed ? 0.99 : (highlighted ? 1.01 : 1.0));
    final headline = widget.meta != null
        ? widget.meta!.formattedHeadline()
        : widget.episode.name;
    final metadataLine = [
      if (widget.meta?.airDate != null && widget.meta!.airDate!.isNotEmpty)
        widget.meta!.airDate!,
      if (widget.meta?.duration != null && widget.meta!.duration!.isNotEmpty)
        widget.meta!.duration!,
    ].join(' · ');

    final card = AnimatedScale(
      scale: scale,
      duration: dur,
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: dur,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: widget.isLastWatched
              ? colors.accentSoft
              : colors.surfaceVariant.withValues(alpha: highlighted ? 0.72 : 0.55),
          borderRadius: BorderRadius.circular(FiraRadius.md),
          border: Border.all(
            color: widget.isLastWatched || highlighted
                ? colors.accent.withValues(alpha: widget.isLastWatched ? 0.65 : 0.45)
                : colors.hairlineBorder,
            width: widget.isLastWatched || highlighted ? 1.1 : 0.75,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(FiraRadius.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onHighlightChanged: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            onTap: widget.disabled ? null : widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(FiraSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      TechBadge(
                        label: widget.episode.name,
                        tone: widget.isLastWatched
                            ? TechBadgeTone.flame
                            : TechBadgeTone.neutral,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: Text(
                          headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: widget.isLastWatched
                                ? colors.accent
                                : Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      if (metadataLine.isNotEmpty) ...[
                        const SizedBox(width: FiraSpacing.sm),
                        Text(
                          metadataLine,
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(width: FiraSpacing.xs),
                      Icon(
                        Icons.play_circle_outline_rounded,
                        size: 20,
                        color: widget.isLastWatched || highlighted
                            ? colors.accent
                            : colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                  if (widget.meta?.summary != null &&
                      widget.meta!.summary!.isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      widget.meta!.summary!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? card
          : MouseRegion(
              cursor: widget.disabled
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() {
                _hovered = false;
                _pressed = false;
              }),
              child: card,
            ),
    );
  }
}
