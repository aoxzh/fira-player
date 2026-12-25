// Sleek IPTV Live TV channel card with heart favorites toggle, desktop hover
// highlight, and live EPG progress bar with elapsed percentage indicator.
//
// Zero raw hex colors: strictly sourced from `tokens.dart`.

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'iptv_models.dart';
import 'iptv_playlists_sheet.dart';

/// Formats a UTC [DateTime] into local `HH:mm` clock text for EPG cards.
String formatIptvEpgClock(DateTime dt) {
  final local = dt.toLocal();
  final h = local.hour.toString().padLeft(2, '0');
  final m = local.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

class IptvChannelCard extends StatefulWidget {
  const IptvChannelCard({
    super.key,
    required this.channel,
    required this.isFavorite,
    required this.nowProgram,
    required this.nextProgram,
    required this.now,
    required this.onTap,
    required this.onToggleFavorite,
    this.lineCount = 1,
    this.onPickLine,
  });

  final IptvChannel channel;
  final bool isFavorite;
  final IptvEpgProgram? nowProgram;
  final IptvEpgProgram? nextProgram;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  /// Number of grouped stream lines for this logical channel (GAP-09).
  final int lineCount;

  /// Optional callback invoked when tapping the subtle `N lines` badge or long-pressing.
  final VoidCallback? onPickLine;

  @override
  State<IptvChannelCard> createState() => _IptvChannelCardState();
}

class _IptvChannelCardState extends State<IptvChannelCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final dur = disableAnimations ? Duration.zero : FiraDurations.fast;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final highlighted = (!isMobile && _hovered) || _focused;
    final channel = widget.channel;
    final nowProgram = widget.nowProgram;
    final nextProgram = widget.nextProgram;
    final progress = (nowProgram?.progressAt(widget.now) ?? 0.0).clamp(
      0.0,
      1.0,
    );
    final elapsedPercent = (progress * 100).round();

    final card = Focus(
      onFocusChange: (hasFocus) {
        if (_focused != hasFocus) setState(() => _focused = hasFocus);
      },
      child: AnimatedContainer(
        duration: dur,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(FiraRadius.card),
          boxShadow: highlighted
              ? [
                  BoxShadow(
                    color: colors.accent.withValues(alpha: 0.14),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : const [],
        ),
        child: FiraSurfaceCard(
          selected: highlighted,
          padding: const EdgeInsets.all(FiraSpacing.md),
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant,
                      borderRadius: BorderRadius.circular(FiraRadius.control),
                      border: Border.all(color: colors.hairlineBorder),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: channel.tvgLogo.isNotEmpty
                        ? Image.network(
                            channel.tvgLogo,
                            width: 40,
                            height: 40,
                            fit: BoxFit.contain,
                            cacheWidth: 80,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => _ChannelFallbackAvatar(
                              channel: channel,
                              colors: colors,
                              textTheme: textTheme,
                            ),
                          )
                        : _ChannelFallbackAvatar(
                            channel: channel,
                            colors: colors,
                            textTheme: textTheme,
                          ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          channel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                channel.group,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                            if (widget.lineCount > 1) ...[
                              const SizedBox(width: FiraSpacing.xs + 2),
                              InkWell(
                                key: Key('iptv_lines_badge_${channel.id}'),
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.tag,
                                ),
                                onTap: widget.onPickLine ?? widget.onTap,
                                child: FiraMetaTag(
                                  label: formatIptvLinesBadge(
                                    Localizations.localeOf(context),
                                    widget.lineCount,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: Key('iptv_fav_btn_${channel.id}'),
                    tooltip: l10n.iptvFavoritesOnly,
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onToggleFavorite,
                    icon: AnimatedSwitcher(
                      duration: dur,
                      child: Icon(
                        widget.isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        key: ValueKey(widget.isFavorite),
                        color: widget.isFavorite
                            ? colors.accent
                            : colors.onSurfaceVariant,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              if (nowProgram != null) ...[
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.only(right: FiraSpacing.xs),
                      decoration: BoxDecoration(
                        color: colors.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${l10n.iptvNowPlaying}: ${nowProgram.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.xs),
                    Text(
                      '$elapsedPercent%',
                      key: Key('iptv_epg_percent_${channel.id}'),
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.accent,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs),
                ClipRRect(
                  key: Key('iptv_epg_progress_${channel.id}'),
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                  child: Container(
                    height: 5,
                    color: colors.surfaceVariant,
                    alignment: Alignment.centerLeft,
                    child: AnimatedFractionallySizedBox(
                      duration: dur,
                      curve: Curves.easeOutCubic,
                      widthFactor: progress,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.accent,
                          borderRadius: BorderRadius.circular(FiraRadius.pill),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        nextProgram != null
                            ? '${l10n.iptvNextUp}: ${nextProgram.title}'
                            : '${formatIptvEpgClock(nowProgram.start)}–${formatIptvEpgClock(nowProgram.stop)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (nextProgram != null) ...[
                      const SizedBox(width: FiraSpacing.xs),
                      Text(
                        '${formatIptvEpgClock(nowProgram.start)}–${formatIptvEpgClock(nowProgram.stop)}',
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ] else
                Text(
                  l10n.iptvNoEpg,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? card
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: card,
            ),
    );
  }
}

class _ChannelFallbackAvatar extends StatelessWidget {
  const _ChannelFallbackAvatar({
    required this.channel,
    required this.colors,
    required this.textTheme,
  });

  final IptvChannel channel;
  final FiraColors colors;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) => channel.tvgChno.isNotEmpty
      ? Text(
          channel.tvgChno,
          style: textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        )
      : Icon(Icons.live_tv_rounded, color: colors.onSurfaceVariant, size: 20);
}
