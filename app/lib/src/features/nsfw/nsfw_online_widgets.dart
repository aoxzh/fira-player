// Reusable Peach-Mitao NSFW Online Hub UI components obeying design/UI_DESIGN_SPEC.md:
// - `NsfwSourcePillBar`: horizontal source switcher pills with health dot + Manage Sources CTA
// - `NsfwOnlineVideoCard`: blur-aware 16:9 work card (strictly <= 2 badges on artwork)
// - `NsfwFailureBanner`: classified failure banner with single Retry button
//
// Zero hardcoded hex colors; all tokens sourced from `context.firaColors` / `FiraPalette`.

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_models.dart';
import 'nsfw_source_diagnostics.dart';
import 'nsfw_ux_l10n.dart';
import 'nsfw_vault_widgets.dart';

/// Top Source Switcher bar: horizontal source pills + health indicator dot + Manage Sources CTA.
class NsfwSourcePillBar extends StatelessWidget {
  const NsfwSourcePillBar({
    super.key,
    required this.sources,
    required this.activeSourceId,
    required this.onSelectSource,
    required this.onManageSources,
    required this.gutter,
  });

  final List<NsfwSourceConfig> sources;
  final String? activeSourceId;
  final ValueChanged<String> onSelectSource;
  final VoidCallback onManageSources;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final enabledSources = sources.where((s) => s.enabled).toList(growable: false);

    return Padding(
      key: const Key('nsfw_source_pill_bar'),
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: enabledSources.isEmpty
                ? Text(
                    nl.noSourcesTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  )
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < enabledSources.length; i++) ...[
                          if (i > 0) const SizedBox(width: FiraSpacing.xs),
                          _SourceHealthPill(
                            source: enabledSources[i],
                            selected: enabledSources[i].id == activeSourceId,
                            onTap: () => onSelectSource(enabledSources[i].id),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          OutlinedButton.icon(
            key: const Key('nsfw_manage_sources_btn'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, FiraSizes.segmentedHeight),
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.xs,
              ),
            ),
            onPressed: onManageSources,
            icon: const Icon(Icons.dns_outlined, size: 16),
            label: Text(
              sources.isEmpty
                  ? nl.manageSources
                  : '${nl.manageSources} (${enabledSources.length})',
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceHealthPill extends StatelessWidget {
  const _SourceHealthPill({
    required this.source,
    required this.selected,
    required this.onTap,
  });

  final NsfwSourceConfig source;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final dotColor = switch (source.lastStatus) {
      'ok' => colors.success,
      'error' => colors.danger,
      _ => colors.onSurfaceVariant,
    };

    return ChoiceChip(
      key: Key('nsfw_source_pill_${source.id}'),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      avatar: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: dotColor,
          shape: BoxShape.circle,
        ),
      ),
      label: Text(
        source.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }
}

/// Responsive Peach-style video card for Discover & Search grids.
/// Strictly respects discreet `blurThumbnails` and the max-2-badge budget on artwork.
class NsfwOnlineVideoCard extends StatelessWidget {
  const NsfwOnlineVideoCard({
    super.key,
    required this.item,
    required this.blurThumbnails,
    required this.onTap,
    this.blurLayerKey,
    this.progressRatio = 0,
    this.subtitleOverride,
  });

  final NsfwVideoSummary item;
  final bool blurThumbnails;
  final VoidCallback onTap;
  final Key? blurLayerKey;
  final double progressRatio;
  final String? subtitleOverride;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    // Max 2 badges on artwork: top-left (release code OR quality) + bottom-right (duration).
    final topLeftBadge = (item.code != null && item.code!.isNotEmpty)
        ? item.code!
        : item.qualityBadge;
    final durationLabel = item.formattedDuration;

    final metaParts = <String>[
      if (subtitleOverride != null && subtitleOverride!.trim().isNotEmpty)
        subtitleOverride!.trim()
      else ...[
        if (item.actors.isNotEmpty) item.actors.first,
        if (item.studio != null && item.studio!.isNotEmpty) item.studio!,
        if (item.releaseDate != null && item.releaseDate!.isNotEmpty)
          item.releaseDate!,
      ],
    ];

    return Material(
      color: colors.surfaceElevated,
      borderRadius: BorderRadius.circular(FiraRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(FiraRadius.card),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.card),
            border: Border.all(color: colors.hairlineBorder, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 10,
                child: LayoutBuilder(
                  builder: (context, constraints) => Stack(
                    fit: StackFit.expand,
                    children: [
                      NsfwDiscreetPosterThumb(
                        url: item.bestArtworkUrl,
                        width: constraints.maxWidth,
                        height: constraints.maxHeight,
                        blurThumbnail: blurThumbnails,
                        blurLayerKey: blurLayerKey,
                        fallbackLabel: item.code ?? item.title,
                      ),
                      if (topLeftBadge != null && topLeftBadge.isNotEmpty)
                        Positioned(
                          top: FiraSpacing.xs + 2,
                          left: FiraSpacing.xs + 2,
                          child: _ArtworkOverlayPill(label: topLeftBadge),
                        ),
                      if (durationLabel != null)
                        Positioned(
                          bottom: FiraSpacing.xs + 2,
                          right: FiraSpacing.xs + 2,
                          child: _ArtworkOverlayPill(label: durationLabel),
                        ),
                      if (progressRatio > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: progressRatio.clamp(0.0, 1.0),
                            minHeight: 3,
                            backgroundColor: colors.scrim.withValues(
                              alpha: 0.45,
                            ),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              colors.accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.sm + 2,
                  FiraSpacing.sm,
                  FiraSpacing.sm + 2,
                  FiraSpacing.sm + 2,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                        height: 1.25,
                      ),
                    ),
                    if (metaParts.isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        metaParts.take(2).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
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
    );
  }
}

class _ArtworkOverlayPill extends StatelessWidget {
  const _ArtworkOverlayPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.xs + 2,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: FiraPalette.oledBackground.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(FiraRadius.tag),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: FiraPalette.cinemaWhiteButton,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Classified failure banner attributing upstream website/source faults clearly
/// (explaining it is NOT a Fira Player bug) with quick actions for Built-in
/// Browser Verification, Switch Source, and Retry.
class NsfwFailureBanner extends StatelessWidget {
  const NsfwFailureBanner({
    super.key,
    required this.failure,
    this.sourceName,
    this.onRetry,
    this.onOpenBrowser,
    this.onSwitchSource,
  });

  final NsfwSourceFailure failure;
  final String? sourceName;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenBrowser;
  final VoidCallback? onSwitchSource;

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final ux = NsfwUxL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context);
    final attribution = NsfwSourceDiagnostics.attribute(
      failure,
      locale,
      sourceName: sourceName,
    );
    final accentIcon = attribution.isCloudflareChallenge
        ? Icons.verified_user_outlined
        : Icons.error_outline_rounded;
    final iconColor = attribution.isCloudflareChallenge
        ? colors.accent
        : colors.danger;
    final showBrowserBtn =
        onOpenBrowser != null && attribution.canOpenBrowser;
    final showSwitchBtn =
        onSwitchSource != null && attribution.canSwitchSource;

    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(accentIcon, size: 19, color: iconColor),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      attribution.headline,
                      key: const Key('nsfw_failure_headline'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      attribution.explanation,
                      key: const Key('nsfw_failure_explanation'),
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    if (failure.message.trim().isNotEmpty &&
                        !attribution.isLocalPolicyBlock) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        failure.message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (showBrowserBtn || showSwitchBtn || onRetry != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                if (showBrowserBtn)
                  attribution.isCloudflareChallenge
                      ? FilledButton.icon(
                          key: const Key('nsfw_failure_open_browser_btn'),
                          onPressed: onOpenBrowser,
                          icon: const Icon(Icons.language_rounded, size: 16),
                          label: Text(ux.cfOpenBrowserBtn),
                        )
                      : OutlinedButton.icon(
                          key: const Key('nsfw_failure_open_browser_btn'),
                          onPressed: onOpenBrowser,
                          icon: const Icon(Icons.language_rounded, size: 16),
                          label: Text(ux.cfOpenBrowserBtn),
                        ),
                if (showSwitchBtn)
                  OutlinedButton.icon(
                    key: const Key('nsfw_failure_switch_source_btn'),
                    onPressed: onSwitchSource,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                    label: Text(ux.cfSwitchSourceBtn),
                  ),
                if (onRetry != null)
                  TextButton.icon(
                    key: const Key('nsfw_failure_retry_btn'),
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(nl.retry),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
