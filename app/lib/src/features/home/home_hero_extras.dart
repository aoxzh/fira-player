// Home Hero & Continue Watching cinema helpers (Infuse 8 / Apple TV+ / FNTV parity):
// - 4-locale remaining runtime formatter (`42m left` / `剩余 42 分钟` / `剩餘 42 分鐘` / `残り 42分`)
// - ClearLogo artwork resolution with crisp title fallback for HomeHeroBanner
// - Hero inline resume progress bar + animated carousel indicator progress fill.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_media_extra_metadata.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';

/// Formats remaining playback duration for [item] in all 4 locales
/// (`en`, `zh-Hans`, `zh-Hant`, `ja`), or returns `null` when not mid-watch.
String? formatRemainingPlaybackLabel(FiraMediaItem item, Locale locale) {
  if (item.positionMs <= 0 || item.isWatched) return null;
  if (item.durationMs <= item.positionMs) return null;
  return formatRemainingDurationMs(item.durationMs - item.positionMs, locale);
}

/// Formats a positive remaining duration [remainingMs] in 4 locales.
String formatRemainingDurationMs(int remainingMs, Locale locale) {
  final mins = (remainingMs / 60000).round();
  if (mins <= 0) {
    return FiraLocaleText.resolve(
      locale,
      en: '< 1m left',
      zhHans: '剩余 < 1 分钟',
      zhHant: '剩餘 < 1 分鐘',
      ja: '残り 1分未満',
    );
  }
  final h = mins ~/ 60;
  final m = mins % 60;
  if (h > 0 && m > 0) {
    return FiraLocaleText.resolve(
      locale,
      en: '${h}h ${m}m left',
      zhHans: '剩余 $h 小时 $m 分钟',
      zhHant: '剩餘 $h 小時 $m 分鐘',
      ja: '残り $h時間$m分',
    );
  }
  if (h > 0) {
    return FiraLocaleText.resolve(
      locale,
      en: '${h}h left',
      zhHans: '剩余 $h 小时',
      zhHant: '剩餘 $h 小時',
      ja: '残り $h時間',
    );
  }
  return FiraLocaleText.resolve(
    locale,
    en: '${m}m left',
    zhHans: '剩余 $m 分钟',
    zhHant: '剩餘 $m 分鐘',
    ja: '残り $m分',
  );
}

/// Builds an Infuse/FNTV-style subtitle line for a [ContinueWatchingCard]
/// combining remaining runtime and completion percentage (e.g. `42m left · 64%`).
String? buildContinueWatchingSubtitle(FiraMediaItem item, Locale locale) {
  final remaining = formatRemainingPlaybackLabel(item, locale);
  if (remaining != null) {
    final pct = (item.progressFraction * 100).round().clamp(1, 99);
    return '$remaining · $pct%';
  }
  if (item.positionMs > 0 && !item.isWatched) {
    final watchedMin = (item.positionMs / 60000).floor().clamp(1, 9999);
    return FiraLocaleText.resolve(
      locale,
      en: '${watchedMin}m watched',
      zhHans: '已观看 $watchedMin 分钟',
      zhHant: '已觀看 $watchedMin 分鐘',
      ja: '$watchedMin分視聴済み',
    );
  }
  return null;
}

/// Renders a Hero item's `local_clearlogo` when available in [FiraMediaExtraMetadata],
/// falling back cleanly to the styled headline text (safe inside or outside [ProviderScope]).
class HomeHeroClearlogoTitle extends StatelessWidget {
  const HomeHeroClearlogoTitle({
    super.key,
    required this.item,
    required this.wide,
    required this.titleStyle,
    this.clearlogoPathOverride,
  });

  final FiraMediaItem item;
  final bool wide;
  final TextStyle? titleStyle;
  final String? clearlogoPathOverride;

  Widget _buildFallbackText() => Text(
    item.title,
    key: const Key('home_hero_title_text'),
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: titleStyle,
  );

  Widget _buildLogoOrFallback(String? logoPath) {
    final trimmed = logoPath?.trim() ?? '';
    if (trimmed.isEmpty) return _buildFallbackText();
    final maxH = wide ? 76.0 : 54.0;
    final maxW = wide ? 380.0 : 250.0;
    final cacheW = wide ? 760 : 500;
    final isHttp =
        trimmed.startsWith('http://') || trimmed.startsWith('https://');
    final image = isHttp
        ? Image.network(
            trimmed,
            key: const Key('home_hero_clearlogo_image'),
            fit: BoxFit.contain,
            alignment: Alignment.centerLeft,
            cacheWidth: cacheW,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _buildFallbackText(),
          )
        : Image.file(
            File(trimmed),
            key: const Key('home_hero_clearlogo_image'),
            fit: BoxFit.contain,
            alignment: Alignment.centerLeft,
            cacheWidth: cacheW,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _buildFallbackText(),
          );
    return Semantics(
      label: item.title,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH, maxWidth: maxW),
        child: image,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (clearlogoPathOverride != null) {
      return _buildLogoOrFallback(clearlogoPathOverride);
    }
    if (item.id <= 0) return _buildFallbackText();
    final hasScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
        null;
    if (!hasScope) return _buildFallbackText();
    return Consumer(
      builder: (_, ref, _) {
        final extra = ref
            .watch(mediaExtraMetadataProvider(item.id))
            .asData
            ?.value;
        return _buildLogoOrFallback(extra?.localClearlogo);
      },
    );
  }
}

/// Compact watch-progress strip rendered on [HomeHeroBanner] when the featured
/// item is actively in progress.
class HomeHeroResumeProgressStrip extends StatelessWidget {
  const HomeHeroResumeProgressStrip({
    super.key,
    required this.item,
    required this.mutedInk,
  });

  final FiraMediaItem item;
  final Color mutedInk;

  @override
  Widget build(BuildContext context) {
    if (item.positionMs <= 0 || item.isWatched || item.durationMs <= 0) {
      return const SizedBox.shrink();
    }
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final frac = item.progressFraction.clamp(0.0, 1.0);
    final remaining = formatRemainingPlaybackLabel(item, locale);
    final pct = (frac * 100).round().clamp(1, 99);

    return ConstrainedBox(
      key: const Key('home_hero_resume_progress'),
      constraints: const BoxConstraints(maxWidth: 320),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 120,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.pill),
              child: LinearProgressIndicator(
                value: frac,
                minHeight: 4,
                backgroundColor: colors.onSurface.withValues(alpha: 0.22),
                valueColor: AlwaysStoppedAnimation(colors.accent),
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          Flexible(
            child: Text(
              remaining != null ? '$remaining · $pct%' : '$pct%',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: mutedInk,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Crisp active indicator pill for [HomeHeroBanner] with spring width expansion
/// and subtle cinema highlight (bounded 240ms transition, zero runaway tickers).
class HomeHeroIndicatorPill extends StatelessWidget {
  const HomeHeroIndicatorPill({
    super.key,
    required this.active,
    required this.isDark,
  });

  final bool active;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final dur = disableAnim ? Duration.zero : FiraDurations.normal;
    final trackColor = colors.onSurface.withValues(
      alpha: isDark ? 0.30 : 0.25,
    );

    return AnimatedContainer(
      duration: dur,
      curve: FiraSprings.fastEffectsCurve,
      width: active ? 30 : 8,
      height: 4.5,
      decoration: BoxDecoration(
        color: active ? colors.onSurface : trackColor,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        boxShadow: active
            ? [
                BoxShadow(
                  color: colors.accent.withValues(alpha: isDark ? 0.40 : 0.25),
                  blurRadius: 6,
                ),
              ]
            : const [],
      ),
    );
  }
}
