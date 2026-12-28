// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// TV 10-Foot 顶部 ~35% Spotlight 焦点舞台（GAP-10a，对标 Nova 6.6 / Streamyfin / Plezy TV）：
// - 随当前获焦的 `TvFocusableCard` 平滑切换剧照背景、标题、年份、评分、技术规格与两行简介；
// - 具备焦点记忆（当遥控焦点切到侧栏或空白区时保留最后聚焦影片，不闪屏/不塌陷）。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';

String _tvSpotlightLocalized(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  return switch (locale.languageCode.toLowerCase()) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };
}

String _formatRuntimeShort(int durationMs) {
  if (durationMs <= 0) return '';
  final totalMin = (durationMs / 60000).round();
  if (totalMin <= 0) return '';
  final hours = totalMin ~/ 60;
  final mins = totalMin % 60;
  if (hours > 0 && mins > 0) return '${hours}h ${mins}m';
  if (hours > 0) return '${hours}h';
  return '${mins}m';
}

/// 在 TV 模式下将任意媒体卡片包裹为唯一 D-Pad 焦点目标 [TvFocusableCard]，
/// 通过 [ExcludeFocus] 避免与卡片内部 `Focus` 产生双重焦点停留，并在获焦时驱动 [TvSpotlightHeader]。
class TvSpotlightFocusableItem extends StatelessWidget {
  const TvSpotlightFocusableItem({
    super.key,
    required this.item,
    required this.child,
    required this.onActivate,
    required this.onFocused,
    this.onLongPress,
    this.autofocus = false,
    this.borderRadius = FiraRadius.posterGrid,
    this.cardKeyPrefix = 'tv_focus_card',
  });

  final FiraMediaItem item;
  final Widget child;
  final VoidCallback onActivate;
  final ValueChanged<FiraMediaItem> onFocused;
  final VoidCallback? onLongPress;
  final bool autofocus;
  final double borderRadius;
  final String cardKeyPrefix;

  @override
  Widget build(BuildContext context) {
    if (!context.uiProfile.isTv) return child;
    return TvFocusableCard(
      key: Key('${cardKeyPrefix}_${item.id}'),
      autofocus: autofocus,
      borderRadius: borderRadius,
      focusedScale: context.uiProfile.focusScale,
      useGoldRing: true,
      semanticLabel: item.title,
      onActivate: onActivate,
      onLongPress: onLongPress,
      onFocusChange: (hasFocus) {
        if (hasFocus) onFocused(item);
      },
      child: ExcludeFocus(child: child),
    );
  }
}

/// TV 10-Foot 顶部约 35% 视口高度的动态 Spotlight 舞台。
class TvSpotlightHeader extends StatelessWidget {
  const TvSpotlightHeader({
    super.key,
    required this.item,
    this.trailingTopAction,
    this.onPlay,
    this.onOpenDetail,
  });

  final FiraMediaItem? item;
  final Widget? trailingTopAction;
  final ValueChanged<FiraMediaItem>? onPlay;
  final ValueChanged<FiraMediaItem>? onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final active = item;
    if (active == null) return const SizedBox.shrink();

    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final textTheme = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final screenSize = MediaQuery.sizeOf(context);
    final stageHeight = (screenSize.height * 0.35).clamp(216.0, 348.0);
    final gutter = context.uiProfile.horizontalGutter;

    final kindLabel = switch (active.kind.toLowerCase()) {
      'series' => _tvSpotlightLocalized(
        locale,
        en: 'SERIES',
        zhHans: '剧集',
        zhHant: '劇集',
        ja: 'シリーズ',
      ),
      'anime' => _tvSpotlightLocalized(
        locale,
        en: 'ANIME',
        zhHans: '番剧',
        zhHant: '番劇',
        ja: 'アニメ',
      ),
      'episode' => _tvSpotlightLocalized(
        locale,
        en: 'EPISODE',
        zhHans: '单集',
        zhHant: '單集',
        ja: 'エピソード',
      ),
      _ => _tvSpotlightLocalized(
        locale,
        en: 'MOVIE',
        zhHans: '电影',
        zhHant: '電影',
        ja: '映画',
      ),
    };

    final runtime = _formatRuntimeShort(active.durationMs);
    final specs = <String>[
      if (active.resolutionBadge != null &&
          active.resolutionBadge!.trim().isNotEmpty)
        active.resolutionBadge!.trim(),
      if (active.hdrBadge != null && active.hdrBadge!.trim().isNotEmpty)
        active.hdrBadge!.trim(),
      if (active.videoCodec != null && active.videoCodec!.trim().isNotEmpty)
        active.videoCodec!.trim().toUpperCase(),
    ].take(3).toList(growable: false);

    final overview = active.overview?.trim();
    final hasProgress = active.progressFraction > 0.02 && !active.isWatched;
    final progressPct = (active.progressFraction * 100).round();

    return SizedBox(
      key: const Key('tv_spotlight_header'),
      width: double.infinity,
      height: stageHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Smooth backdrop crossfade
          AnimatedSwitcher(
            duration: disableAnimations ? Duration.zero : FiraDurations.slow,
            switchInCurve: FiraSprings.fastEffectsCurve,
            child: SizedBox.expand(
              key: ValueKey(
                'tv_spotlight_bg_${active.id}_${active.backdropPath ?? active.posterPath ?? active.title}',
              ),
              child: _TvSpotlightBackdrop(item: active),
            ),
          ),
          // Left-to-right readability scrim
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                stops: const [0.0, 0.48, 0.85, 1.0],
                colors: isDark
                    ? [
                        scaffoldBg.withValues(alpha: 0.96),
                        scaffoldBg.withValues(alpha: 0.78),
                        scaffoldBg.withValues(alpha: 0.30),
                        Colors.transparent,
                      ]
                    : [
                        scaffoldBg.withValues(alpha: 0.96),
                        scaffoldBg.withValues(alpha: 0.82),
                        scaffoldBg.withValues(alpha: 0.32),
                        Colors.transparent,
                      ],
              ),
            ),
          ),
          // Bottom-to-top melt into canvas
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.55, 1.0],
                colors: [
                  scaffoldBg.withValues(alpha: 0.18),
                  Colors.transparent,
                  scaffoldBg,
                ],
              ),
            ),
          ),
          // Foreground spotlight info stage
          Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.lg,
              gutter,
              FiraSpacing.md,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: AnimatedSwitcher(
                      duration: disableAnimations
                          ? Duration.zero
                          : FiraDurations.fast,
                      switchInCurve: Curves.easeOutCubic,
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        alignment: Alignment.bottomLeft,
                        children: [
                          ...previousChildren,
                          ?currentChild,
                        ],
                      ),
                      child: Column(
                        key: ValueKey('tv_spotlight_meta_${active.id}'),
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FiraMetaTag(
                                label: kindLabel,
                                tone: FiraMetaTagTone.accent,
                              ),
                              if (hasProgress) ...[
                                const SizedBox(width: FiraSpacing.sm),
                                FiraMetaTag(
                                  label: _tvSpotlightLocalized(
                                    locale,
                                    en: 'Resume · $progressPct%',
                                    zhHans: '继续观看 · $progressPct%',
                                    zhHant: '繼續觀看 · $progressPct%',
                                    ja: '続きから再生 · $progressPct%',
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: FiraSpacing.sm),
                          Text(
                            active.title,
                            key: const Key('tv_spotlight_title'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: FiraSpacing.xs + 2),
                          Wrap(
                            spacing: FiraSpacing.sm,
                            runSpacing: FiraSpacing.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (active.year != null)
                                Text(
                                  '${active.year}',
                                  key: const Key('tv_spotlight_year'),
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              if (active.rating != null &&
                                  active.rating! > 0) ...[
                                Text(
                                  '★ ${active.rating!.toStringAsFixed(1)}',
                                  key: const Key('tv_spotlight_rating'),
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: colors.flameGold,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                              if (runtime.isNotEmpty)
                                Text(
                                  runtime,
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              for (final spec in specs)
                                FiraMetaTag(label: spec),
                            ],
                          ),
                          if (overview != null && overview.isNotEmpty) ...[
                            const SizedBox(height: FiraSpacing.sm),
                            Text(
                              overview,
                              key: const Key('tv_spotlight_overview'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodyMedium?.copyWith(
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
                if (trailingTopAction != null)
                  Align(
                    alignment: Alignment.topRight,
                    child: trailingTopAction!,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TvSpotlightBackdrop extends StatelessWidget {
  const _TvSpotlightBackdrop({required this.item});

  final FiraMediaItem item;

  @override
  Widget build(BuildContext context) {
    final path = (item.backdropPath ?? item.posterPath)?.trim() ?? '';
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return Image.network(
        path,
        fit: BoxFit.cover,
        alignment: Alignment.centerRight,
        cacheWidth: 1280,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }
    if (path.isNotEmpty) {
      return Image.file(
        File(path),
        fit: BoxFit.cover,
        alignment: Alignment.centerRight,
        cacheWidth: 1280,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }
    return _fallback();
  }

  Widget _fallback() {
    final hash = item.title.hashCode.abs();
    final hueShift = (hash % 40) - 20;
    final left = HSLColor.fromAHSL(
      1,
      (236 + hueShift) % 360,
      0.26,
      0.10,
    ).toColor();
    final right = HSLColor.fromAHSL(
      1,
      (24 + (hueShift ~/ 2)) % 360,
      0.44,
      0.18,
    ).toColor();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [left, right],
        ),
      ),
    );
  }
}
