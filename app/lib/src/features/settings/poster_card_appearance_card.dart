// FNTV 1.5.2 & Apple Infuse 8 Poster Card Display Customizer:
// Live interactive poster preview + persisted toggles for Rating badge,
// Watched/Unwatched indicator, Format/HDR badge, and Clean Poster Wall (titles).

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import 'settings_card_primitives.dart';

/// SQLite setting key persisting poster & backdrop card display preferences.
const String kPosterCardDisplaySettingKey = 'appearance.card_display_json';

/// User customization preferences for PosterCard & LibraryBackdropCard overlays.
@immutable
class PosterCardDisplayPrefs {
  const PosterCardDisplayPrefs({
    this.showRatingBadge = false,
    this.showWatchedBadge = true,
    this.showFormatBadge = true,
    this.showCardTitles = true,
  });

  static const PosterCardDisplayPrefs defaults = PosterCardDisplayPrefs();

  /// Opt-in rating corner pill (`★ 8.6`) on poster cards (FNTV parity).
  final bool showRatingBadge;

  /// Top-left watched checkmark or unwatched episode count pill.
  final bool showWatchedBadge;

  /// Top-right format/HDR micro-badge (`DV` / `HDR` / `4K`).
  final bool showFormatBadge;

  /// Show title & year/metadata rows under 2:3 posters (false = Infuse Clean Wall).
  final bool showCardTitles;

  bool get isDefault => this == defaults;

  PosterCardDisplayPrefs copyWith({
    bool? showRatingBadge,
    bool? showWatchedBadge,
    bool? showFormatBadge,
    bool? showCardTitles,
  }) => PosterCardDisplayPrefs(
    showRatingBadge: showRatingBadge ?? this.showRatingBadge,
    showWatchedBadge: showWatchedBadge ?? this.showWatchedBadge,
    showFormatBadge: showFormatBadge ?? this.showFormatBadge,
    showCardTitles: showCardTitles ?? this.showCardTitles,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'showRatingBadge': showRatingBadge,
    'showWatchedBadge': showWatchedBadge,
    'showFormatBadge': showFormatBadge,
    'showCardTitles': showCardTitles,
  };

  String toJsonString() => jsonEncode(toJson());

  static PosterCardDisplayPrefs fromJsonString(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return defaults;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) return defaults;
      bool readBool(String key, bool fallback) {
        final v = decoded[key];
        return v is bool ? v : fallback;
      }

      return PosterCardDisplayPrefs(
        showRatingBadge: readBool('showRatingBadge', false),
        showWatchedBadge: readBool('showWatchedBadge', true),
        showFormatBadge: readBool('showFormatBadge', true),
        showCardTitles: readBool('showCardTitles', true),
      );
    } catch (_) {
      return defaults;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PosterCardDisplayPrefs &&
      other.showRatingBadge == showRatingBadge &&
      other.showWatchedBadge == showWatchedBadge &&
      other.showFormatBadge == showFormatBadge &&
      other.showCardTitles == showCardTitles;

  @override
  int get hashCode => Object.hash(
    showRatingBadge,
    showWatchedBadge,
    showFormatBadge,
    showCardTitles,
  );
}

/// Riverpod provider persisting [PosterCardDisplayPrefs] in SQLite settings.
final posterCardDisplayPrefsProvider =
    NotifierProvider<PosterCardDisplayPrefsNotifier, PosterCardDisplayPrefs>(
      PosterCardDisplayPrefsNotifier.new,
    );

class PosterCardDisplayPrefsNotifier extends Notifier<PosterCardDisplayPrefs> {
  bool _hydrated = false;
  int _revision = 0;

  @override
  PosterCardDisplayPrefs build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(reload());
    }
    return PosterCardDisplayPrefs.defaults;
  }

  Future<void> reload() async {
    final rev = _revision;
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .getSetting(kPosterCardDisplaySettingKey);
      if (!ref.mounted || _revision != rev) return;
      state = PosterCardDisplayPrefs.fromJsonString(raw);
    } catch (_) {}
  }

  Future<void> update(PosterCardDisplayPrefs next) async {
    _revision++;
    state = next;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(kPosterCardDisplaySettingKey, next.toJsonString());
    } catch (_) {}
  }

  Future<void> reset() => update(PosterCardDisplayPrefs.defaults);
}

/// Settings → Appearance card with a live 2:3 poster preview and 4 toggles.
class PosterCardAppearanceCard extends ConsumerWidget {
  const PosterCardAppearanceCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(posterCardDisplayPrefsProvider);
    final notifier = ref.read(posterCardDisplayPrefsProvider.notifier);
    final colors = context.firaColors;

    final title = FiraLocaleText.of(
      context,
      en: 'Poster Wall & Card Style',
      zhHans: '海报墙与卡片样式',
      zhHant: '海報牆與卡片樣式',
      ja: 'ポスター壁とカード表示',
    );
    final subtitle = FiraLocaleText.of(
      context,
      en: 'Customize corner badges and titles across Home and Library poster walls.',
      zhHans: '自定义首页与片库海报卡片的角标显示与无文字纯净海报墙模式。',
      zhHant: '自訂首頁與片庫海報卡片的角標顯示與無文字純淨海報牆模式。',
      ja: 'ホームやライブラリのポスターカードのバッジ表示やタイトル非表示を切り替えます。',
    );
    final resetLabel = FiraLocaleText.of(
      context,
      en: 'Reset',
      zhHans: '恢复默认',
      zhHant: '重設預設值',
      ja: '初期値に戻す',
    );

    final switchesColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          key: const Key('poster_pref_rating_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            FiraLocaleText.of(
              context,
              en: 'Rating Badge',
              zhHans: '评分角标',
              zhHant: '評分角標',
              ja: '評価スコアバッジ',
            ),
          ),
          subtitle: Text(
            FiraLocaleText.of(
              context,
              en: 'Show ★ rating pill on unwatched poster corners',
              zhHans: '在海报左上角展示 ★ 评分标签（严守最多 2 个角标）',
              zhHant: '在海報左上角顯示 ★ 評分標籤（嚴守最多 2 個角標）',
              ja: 'ポスター左上に ★ 評価バッジを表示（最大2バッジ厳守）',
            ),
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          value: prefs.showRatingBadge,
          onChanged: (v) => notifier.update(prefs.copyWith(showRatingBadge: v)),
        ),
        SwitchListTile(
          key: const Key('poster_pref_watched_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            FiraLocaleText.of(
              context,
              en: 'Watched Indicator',
              zhHans: '“已观看”与未看集数标记',
              zhHant: '「已觀看」與未看集數標記',
              ja: '視聴済み / 未視聴バッジ',
            ),
          ),
          value: prefs.showWatchedBadge,
          onChanged: (v) =>
              notifier.update(prefs.copyWith(showWatchedBadge: v)),
        ),
        SwitchListTile(
          key: const Key('poster_pref_format_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            FiraLocaleText.of(
              context,
              en: 'Resolution / HDR Badge',
              zhHans: '分辨率 / HDR 规格角标',
              zhHant: '解析度 / HDR 規格角標',
              ja: '解像度 / HDR バッジ',
            ),
          ),
          value: prefs.showFormatBadge,
          onChanged: (v) => notifier.update(prefs.copyWith(showFormatBadge: v)),
        ),
        SwitchListTile(
          key: const Key('poster_pref_titles_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            FiraLocaleText.of(
              context,
              en: 'Show Titles Below Posters',
              zhHans: '显示海报下方片名',
              zhHant: '顯示海報下方片名',
              ja: 'ポスター下にタイトルを表示',
            ),
          ),
          subtitle: Text(
            FiraLocaleText.of(
              context,
              en: 'Turn off for a borderless Infuse-style Clean Poster Wall',
              zhHans: '关闭后进入无文字纯净影院海报墙模式',
              zhHant: '關閉後進入無文字純淨影院海報牆模式',
              ja: 'オフにするとタイトルなしのクリーンなポスター壁になります',
            ),
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          value: prefs.showCardTitles,
          onChanged: (v) => notifier.update(prefs.copyWith(showCardTitles: v)),
        ),
      ],
    );

    return SettingsCardSurface(
      key: const Key('settings_poster_card_appearance_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.style_outlined,
            title: title,
            subtitle: subtitle,
            trailing: prefs.isDefault
                ? null
                : TextButton(
                    key: const Key('poster_pref_reset_btn'),
                    onPressed: notifier.reset,
                    child: Text(resetLabel),
                  ),
          ),
          const SizedBox(height: FiraSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final preview = _LivePosterPreviewCard(prefs: prefs);
              if (constraints.maxWidth < 480) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(child: preview),
                    const SizedBox(height: FiraSpacing.md),
                    switchesColumn,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  preview,
                  const SizedBox(width: FiraSpacing.xl),
                  Expanded(child: switchesColumn),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _LivePosterPreviewCard extends StatelessWidget {
  const _LivePosterPreviewCard({required this.prefs});

  final PosterCardDisplayPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final dur = disableAnim ? Duration.zero : FiraDurations.fast;
    const badgeInset = FiraSpacing.xs + 2;
    final badgeRadius = FiraRadius.concentricBorderRadius(
      FiraRadius.posterGrid,
      badgeInset,
    );

    final sampleTitle = FiraLocaleText.of(
      context,
      en: 'Interstellar',
      zhHans: '星际穿越',
      zhHant: '星際效應',
      ja: 'インターステラー',
    );

    // Strictly honors UI_DESIGN_SPEC <= 2 corner badges:
    // Top-left: Rating (when opted in) or Watched checkmark; Top-right: Format/HDR.
    final showTopLeftRating = prefs.showRatingBadge;
    final showTopLeftWatched = !showTopLeftRating && prefs.showWatchedBadge;

    return SizedBox(
      key: const Key('poster_appearance_live_preview'),
      width: 132,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          HSLColor.fromAHSL(1, 224, 0.36, 0.14).toColor(),
                          HSLColor.fromAHSL(1, 24, 0.52, 0.20).toColor(),
                        ],
                      ),
                    ),
                    child: Center(
                      child: Icon(
                        Icons.movie_filter_rounded,
                        size: 34,
                        color: FiraPalette.cinemaWhiteButton.withValues(
                          alpha: 0.42,
                        ),
                      ),
                    ),
                  ),
                  if (showTopLeftRating)
                    Positioned(
                      top: badgeInset,
                      left: badgeInset,
                      child: FiraCinemaOverlayBadge(
                        key: const Key('preview_rating_badge'),
                        icon: Icons.star_rounded,
                        iconSize: 11,
                        label: '8.8',
                        opacity: 0.84,
                        borderRadius: badgeRadius,
                      ),
                    )
                  else if (showTopLeftWatched)
                    Positioned(
                      top: badgeInset,
                      left: badgeInset,
                      child: FiraCinemaOverlayBadge(
                        key: const Key('preview_watched_badge'),
                        icon: Icons.check_rounded,
                        iconSize: 13,
                        opacity: 0.80,
                        borderRadius: badgeRadius,
                        padding: const EdgeInsets.all(3.5),
                      ),
                    ),
                  if (prefs.showFormatBadge)
                    Positioned(
                      top: badgeInset,
                      right: badgeInset,
                      child: const FiraCinemaOverlayBadge(
                        key: Key('preview_format_badge'),
                        label: 'DV',
                      ),
                    ),
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          FiraRadius.posterGrid,
                        ),
                        border: Border.all(
                          color: colors.hairlineBorder,
                          width: 0.85,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: dur,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: prefs.showCardTitles
                ? Padding(
                    key: const Key('preview_card_title_area'),
                    padding: const EdgeInsets.only(top: FiraSpacing.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          sampleTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '2014 · ★ 8.8',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
