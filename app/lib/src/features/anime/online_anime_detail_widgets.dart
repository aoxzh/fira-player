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
import 'online_anime_cards.dart';

/// User-selected recovery action from [showAnimeStreamErrorDialog].
enum AnimeStreamErrorActionKind {
  verifyCloudflare,
  switchSource,
  checkInBuiltInBrowser,
  retry,
  playManualUrl,
}

@immutable
class AnimeStreamErrorAction {
  const AnimeStreamErrorAction(this.kind, {this.manualUrl});

  final AnimeStreamErrorActionKind kind;
  final String? manualUrl;
}

/// Shows a clear, honest upstream attribution & recovery dialog when episode
/// stream resolution fails (Cloudflare verification vs upstream site/route fault).
Future<AnimeStreamErrorAction?> showAnimeStreamErrorDialog(
  BuildContext context, {
  required AnimeSourceDiagnostic diagnostic,
  required String pageUrl,
  bool? autoPromptEnabled,
  ValueChanged<bool>? onToggleAutoPrompt,
}) async {
  final l10n = AppLocalizations.of(context);
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final pasteCtrl = TextEditingController();
  var showManualPaste = false;
  var localAutoPrompt = autoPromptEnabled;

  final action = await showDialog<AnimeStreamErrorAction?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        key: const Key('anime_stream_error_dialog'),
        contentPadding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.lg,
          FiraSpacing.lg,
          FiraSpacing.sm,
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimeSourceErrorCard(
                  compact: true,
                  diagnostic: diagnostic,
                  autoPromptEnabled: localAutoPrompt,
                  onToggleAutoPrompt: onToggleAutoPrompt != null
                      ? (v) {
                          setDialogState(() => localAutoPrompt = v);
                          onToggleAutoPrompt(v);
                        }
                      : null,
                  onVerifyInBuiltInBrowser: diagnostic.isCloudflare
                      ? () => Navigator.of(ctx).pop(
                          const AnimeStreamErrorAction(
                            AnimeStreamErrorActionKind.verifyCloudflare,
                          ),
                        )
                      : null,
                  onSwitchSource: () => Navigator.of(ctx).pop(
                    const AnimeStreamErrorAction(
                      AnimeStreamErrorActionKind.switchSource,
                    ),
                  ),
                  onCheckInBuiltInBrowser: !diagnostic.isCloudflare
                      ? () => Navigator.of(ctx).pop(
                          const AnimeStreamErrorAction(
                            AnimeStreamErrorActionKind.checkInBuiltInBrowser,
                          ),
                        )
                      : null,
                  onRetry: () => Navigator.of(ctx).pop(
                    const AnimeStreamErrorAction(
                      AnimeStreamErrorActionKind.retry,
                    ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.xs,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: () => setDialogState(
                        () => showManualPaste = !showManualPaste,
                      ),
                      icon: Icon(
                        showManualPaste
                            ? Icons.expand_less_rounded
                            : Icons.link_rounded,
                        size: 16,
                      ),
                      label: Text(
                        zh ? '手动粘贴视频流地址（可选）' : 'Paste Stream URL (Optional)',
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final ok = await openExternalUrl(pageUrl);
                        if (!ok) {
                          await Clipboard.setData(ClipboardData(text: pageUrl));
                        }
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: Text(l10n.animeOpenInBrowser),
                    ),
                  ],
                ),
                if (showManualPaste) ...[
                  const SizedBox(height: FiraSpacing.xs),
                  TextField(
                    controller: pasteCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: l10n.animePasteStreamUrl,
                      hintText: l10n.animePasteStreamHint,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.serverCancel),
          ),
          if (showManualPaste)
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop(
                AnimeStreamErrorAction(
                  AnimeStreamErrorActionKind.playManualUrl,
                  manualUrl: pasteCtrl.text.trim(),
                ),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(l10n.actionPlay),
            ),
        ],
      ),
    ),
  );
  pasteCtrl.dispose();
  return action;
}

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

/// Top metadata hero card for `OnlineAnimeDetailPage` (poster, Bangumi info,
/// synopsis, alternative source selector, resume play, and watchlist status).
class AnimeDetailHeroCard extends StatelessWidget {
  const AnimeDetailHeroCard({
    super.key,
    required this.activeRule,
    required this.activeItem,
    required this.effectiveCover,
    required this.subject,
    required this.record,
    required this.isFavorite,
    required this.synopsisExpanded,
    required this.onToggleSynopsis,
    required this.alternatives,
    required this.onSelectAlternative,
    required this.activeRoad,
    required this.selectedRoad,
    required this.resolving,
    required this.onPlayEpisode,
    required this.onChangeWatchStatus,
  });

  final KazumiRuleModel activeRule;
  final KazumiSearchItem activeItem;
  final String? effectiveCover;
  final BangumiSubjectDetail? subject;
  final KazumiWatchRecord? record;
  final bool isFavorite;
  final bool synopsisExpanded;
  final VoidCallback onToggleSynopsis;
  final List<(KazumiRuleModel, KazumiSearchItem)> alternatives;
  final void Function(KazumiRuleModel rule, KazumiSearchItem item)
  onSelectAlternative;
  final KazumiRoad? activeRoad;
  final int selectedRoad;
  final bool resolving;
  final void Function(KazumiRoad road, int epIndex) onPlayEpisode;
  final ValueChanged<KazumiWatchStatus> onChangeWatchStatus;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');

    return FiraSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimeDetailPosterCover(url: effectiveCover),
              const SizedBox(width: FiraSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.sm,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FiraMetaTag(label: activeRule.name),
                        if (subject?.rating != null && subject!.rating! > 0)
                          FiraMetaTag(
                            label: '★ ${subject!.rating!.toStringAsFixed(1)}',
                          ),
                        if (isFavorite)
                          FiraMetaTag(
                            label: l10n.animeTrackedBadge,
                            tone: FiraMetaTagTone.accent,
                          ),
                        if (record != null &&
                            record!.lastEpisodeName.isNotEmpty)
                          FiraMetaTag(label: record!.lastEpisodeName),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      activeItem.title,
                      style: textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (subject?.originalTitle != null &&
                        subject!.originalTitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subject!.originalTitle!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (subject?.airDate != null &&
                        subject!.airDate!.isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        subject!.airDate!,
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (subject != null && subject!.tags.isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.sm),
                      Wrap(
                        spacing: FiraSpacing.xs,
                        runSpacing: FiraSpacing.xs,
                        children: [
                          for (final tag in subject!.tags)
                            FiraMetaTag(label: tag),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (subject?.summary != null && subject!.summary!.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            Text(
              l10n.animeSynopsisTitle,
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            GestureDetector(
              onTap: onToggleSynopsis,
              child: AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : FiraDurations.fast,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topLeft,
                child: Text(
                  subject!.summary!,
                  maxLines: synopsisExpanded ? null : 3,
                  overflow: synopsisExpanded
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ],
          if (alternatives.length > 1) ...[
            const SizedBox(height: FiraSpacing.md),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final alt in alternatives)
                  ChoiceChip(
                    label: Text(alt.$1.name),
                    selected: alt.$1.name == activeRule.name,
                    onSelected: (_) => onSelectAlternative(alt.$1, alt.$2),
                  ),
              ],
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (activeRoad != null && activeRoad!.episodes.isNotEmpty)
                FilledButton.icon(
                  key: const Key('anime_resume_play_btn'),
                  onPressed: resolving
                      ? null
                      : () {
                          final targetEp =
                              (record != null &&
                                  record!.lastRoadIndex == selectedRoad)
                              ? record!.lastEpisodeIndex.clamp(
                                  0,
                                  activeRoad!.episodes.length - 1,
                                )
                              : 0;
                          onPlayEpisode(activeRoad!, targetEp);
                        },
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    record != null && record!.lastEpisodeName.isNotEmpty
                        ? '${zh ? '续播' : 'Resume'} · ${record!.lastEpisodeName}'
                        : l10n.actionPlay,
                  ),
                ),
              PopupMenuButton<KazumiWatchStatus>(
                key: const Key('anime_status_selector'),
                initialValue:
                    record?.watchStatus ?? KazumiWatchStatus.watching,
                onSelected: onChangeWatchStatus,
                itemBuilder: (_) => [
                  for (final st in KazumiWatchStatus.values)
                    PopupMenuItem(
                      value: st,
                      child: Text(kazumiWatchStatusLabel(st, l10n, zh)),
                    ),
                ],
                child: Chip(
                  avatar: const Icon(Icons.bookmark_add_outlined, size: 16),
                  label: Text(
                    kazumiWatchStatusLabel(
                      record?.watchStatus ?? KazumiWatchStatus.watching,
                      l10n,
                      zh,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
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
