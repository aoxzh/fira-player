// Expanded Library Filter Facets modal & active filter chips strip
// (Infuse P1 #8 / FNTV P2 #13).

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'library_facets.dart';
import 'library_state.dart';

String facetL10n(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => switch (locale.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};

String matchStatusLabel(Locale locale, LibraryMatchStatusFilter s) =>
    switch (s) {
      LibraryMatchStatusFilter.all => facetL10n(
        locale,
        en: 'All',
        zhHans: '全部',
        zhHant: '全部',
        ja: 'すべて',
      ),
      LibraryMatchStatusFilter.matched => facetL10n(
        locale,
        en: 'Matched',
        zhHans: '已匹配',
        zhHant: '已匹配',
        ja: '一致済み',
      ),
      LibraryMatchStatusFilter.unmatched => facetL10n(
        locale,
        en: 'Unmatched',
        zhHans: '未匹配',
        zhHant: '未匹配',
        ja: '未一致',
      ),
    };

String recognitionStatusLabel(
  Locale locale,
  LibraryRecognitionStatusFilter s,
) => switch (s) {
  LibraryRecognitionStatusFilter.all => facetL10n(
    locale,
    en: 'All',
    zhHans: '全部',
    zhHant: '全部',
    ja: 'すべて',
  ),
  LibraryRecognitionStatusFilter.unmatched => facetL10n(
    locale,
    en: 'Unmatched',
    zhHans: '未匹配',
    zhHant: '未匹配',
    ja: '未一致',
  ),
  LibraryRecognitionStatusFilter.onlineMatched => facetL10n(
    locale,
    en: 'Online Matched',
    zhHans: '在线刮削',
    zhHant: '線上刮削',
    ja: 'オンライン一致',
  ),
  LibraryRecognitionStatusFilter.nfoMatched => facetL10n(
    locale,
    en: 'NFO Matched',
    zhHans: 'NFO 匹配',
    zhHant: 'NFO 匹配',
    ja: 'NFO 一致',
  ),
  LibraryRecognitionStatusFilter.locked => facetL10n(
    locale,
    en: 'Locked',
    zhHans: '已锁定',
    zhHant: '已鎖定',
    ja: 'ロック済み',
  ),
};

String watchStatusLabel(Locale locale, LibraryWatchStatusFilter s) =>
    switch (s) {
      LibraryWatchStatusFilter.all => facetL10n(
        locale,
        en: 'All',
        zhHans: '全部',
        zhHant: '全部',
        ja: 'すべて',
      ),
      LibraryWatchStatusFilter.unwatched => facetL10n(
        locale,
        en: 'Unwatched',
        zhHans: '未观看',
        zhHant: '未觀看',
        ja: '未視聴',
      ),
      LibraryWatchStatusFilter.inProgress => facetL10n(
        locale,
        en: 'In Progress',
        zhHans: '观看中',
        zhHant: '觀看中',
        ja: '視聴中',
      ),
      LibraryWatchStatusFilter.watched => facetL10n(
        locale,
        en: 'Watched',
        zhHans: '已观看',
        zhHant: '已觀看',
        ja: '視聴済み',
      ),
    };

Set<T> toggleFacetInSet<T>(Set<T> source, T value, bool selected) {
  final next = Set<T>.of(source);
  if (selected) {
    next.add(value);
  } else {
    next.remove(value);
  }
  return next;
}

/// Opens the expanded Library Filter Facets adaptive modal sheet.
Future<void> showLibraryFiltersSheet({
  required BuildContext context,
  required bool hdrOnly,
  required String? selectedGenre,
  required LibraryYearRange yearRange,
  required LibraryFacetFilter facets,
  required List<FiraGenreCount> genres,
  required ValueChanged<bool> onToggleHdr,
  required ValueChanged<String?> onSelectGenre,
  required ValueChanged<LibraryYearRange> onSelectYearRange,
  required ValueChanged<LibraryFacetFilter> onUpdateFacets,
  required VoidCallback onClearFilters,
  VoidCallback? onSaveAsSmartCollection,
}) async {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context);
  var localHdr = hdrOnly;
  var localGenre = selectedGenre;
  var localYear = yearRange;
  var localFacets = facets;

  await showFiraAdaptiveSheet<void>(
    context: context,
    title: facetL10n(
      locale,
      en: 'Filters',
      zhHans: '筛选条件',
      zhHant: '篩選條件',
      ja: 'フィルター',
    ),
    maxDialogWidth: 540,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        void updateFacets(LibraryFacetFilter next) {
          setSheetState(() => localFacets = next);
          onUpdateFacets(next);
        }

        return Column(
          key: const Key('library_filters_sheet'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FiraSectionHeader(
                      title: facetL10n(
                        locale,
                        en: 'Dynamic Range',
                        zhHans: '动态范围',
                        zhHant: '動態範圍',
                        ja: 'ダイナミックレンジ',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        FilterChip(
                          key: const Key('library_hdr_chip'),
                          label: const Text('HDR / DV'),
                          selected: localHdr,
                          onSelected: (v) {
                            setSheetState(() => localHdr = v);
                            onToggleHdr(v);
                          },
                        ),
                        for (final dr in LibraryDynamicRange.values)
                          FilterChip(
                            key: Key('library_facet_dr_${dr.id}'),
                            label: Text(dr.label),
                            selected: localFacets.dynamicRanges.contains(dr),
                            onSelected: (v) => updateFacets(
                              localFacets.copyWith(
                                dynamicRanges: toggleFacetInSet(
                                  localFacets.dynamicRanges,
                                  dr,
                                  v,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(title: l10n.libraryGenre),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      key: const Key('library_genre_filter_btn'),
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        ChoiceChip(
                          label: Text(l10n.libraryAllGenres),
                          selected: localGenre == null,
                          onSelected: (_) {
                            setSheetState(() => localGenre = null);
                            onSelectGenre(null);
                          },
                        ),
                        for (final g in genres)
                          ChoiceChip(
                            label: Text('${g.name} (${g.itemCount})'),
                            selected: localGenre == g.name,
                            onSelected: (_) {
                              setSheetState(() => localGenre = g.name);
                              onSelectGenre(g.name);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(title: l10n.libraryYear),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      key: const Key('library_year_filter_btn'),
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        for (final y in LibraryYearRange.values)
                          ChoiceChip(
                            label: Text(y.localizedLabel(l10n)),
                            selected: localYear == y,
                            onSelected: (_) {
                              setSheetState(() => localYear = y);
                              onSelectYearRange(y);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(
                      title: facetL10n(
                        locale,
                        en: 'Resolution',
                        zhHans: '分辨率',
                        zhHant: '解析度',
                        ja: '解像度',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        for (final tier in LibraryResolutionTier.values)
                          FilterChip(
                            key: Key('library_facet_res_${tier.id}'),
                            label: Text(tier.label),
                            selected: localFacets.resolutions.contains(tier),
                            onSelected: (v) => updateFacets(
                              localFacets.copyWith(
                                resolutions: toggleFacetInSet(
                                  localFacets.resolutions,
                                  tier,
                                  v,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(
                      title: facetL10n(
                        locale,
                        en: 'Video Codec',
                        zhHans: '视频编码',
                        zhHant: '視訊編碼',
                        ja: '映像コーデック',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        for (final codec in LibraryVideoCodec.values)
                          FilterChip(
                            key: Key('library_facet_codec_${codec.id}'),
                            label: Text(codec.label),
                            selected: localFacets.videoCodecs.contains(codec),
                            onSelected: (v) => updateFacets(
                              localFacets.copyWith(
                                videoCodecs: toggleFacetInSet(
                                  localFacets.videoCodecs,
                                  codec,
                                  v,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(
                      title: facetL10n(
                        locale,
                        en: 'Audio Spec',
                        zhHans: '音频规格',
                        zhHant: '音訊規格',
                        ja: 'オーディオ仕様',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        for (final audio in LibraryAudioSpec.values)
                          FilterChip(
                            key: Key('library_facet_audio_${audio.id}'),
                            label: Text(audio.label),
                            selected: localFacets.audioSpecs.contains(audio),
                            onSelected: (v) => updateFacets(
                              localFacets.copyWith(
                                audioSpecs: toggleFacetInSet(
                                  localFacets.audioSpecs,
                                  audio,
                                  v,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(
                      title: facetL10n(
                        locale,
                        en: 'Match Status',
                        zhHans: '刮削匹配状态',
                        zhHant: '刮削匹配狀態',
                        ja: 'マッチ状態',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        for (final ms in LibraryMatchStatusFilter.values)
                          ChoiceChip(
                            key: Key('library_facet_match_${ms.id}'),
                            label: Text(matchStatusLabel(locale, ms)),
                            selected: localFacets.matchStatus == ms,
                            onSelected: (_) => updateFacets(
                              localFacets.copyWith(matchStatus: ms),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(
                      title: facetL10n(
                        locale,
                        en: 'Recognition Status',
                        zhHans: '识别状态',
                        zhHant: '識別狀態',
                        ja: '認識状態',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        for (final rs in LibraryRecognitionStatusFilter.values)
                          ChoiceChip(
                            key: Key('library_facet_recognition_${rs.id}'),
                            label: Text(recognitionStatusLabel(locale, rs)),
                            selected: localFacets.recognitionStatus == rs,
                            onSelected: (_) => updateFacets(
                              localFacets.copyWith(recognitionStatus: rs),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(
                      title: facetL10n(
                        locale,
                        en: 'Watch Status',
                        zhHans: '观看状态',
                        zhHant: '觀看狀態',
                        ja: '視聴状態',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        for (final ws in LibraryWatchStatusFilter.values)
                          ChoiceChip(
                            key: Key('library_facet_watch_${ws.id}'),
                            label: Text(watchStatusLabel(locale, ws)),
                            selected: localFacets.watchStatus == ws,
                            onSelected: (_) => updateFacets(
                              localFacets.copyWith(watchStatus: ws),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),

                    FiraSectionHeader(
                      title: facetL10n(
                        locale,
                        en: 'Minimum Rating',
                        zhHans: '最低评分',
                        zhHant: '最低評分',
                        ja: '最低評価',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        for (final rating in <double?>[null, 7.0, 8.0, 9.0])
                          ChoiceChip(
                            key: Key(
                              rating == null
                                  ? 'library_facet_rating_any'
                                  : 'library_facet_rating_${rating.toInt()}',
                            ),
                            label: Text(
                              rating == null
                                  ? facetL10n(
                                      locale,
                                      en: 'Any',
                                      zhHans: '不限',
                                      zhHant: '不限',
                                      ja: '指定なし',
                                    )
                                  : '★ ${rating.toStringAsFixed(1)}+',
                            ),
                            selected: localFacets.minRating == rating,
                            onSelected: (_) => updateFacets(
                              localFacets.copyWith(minRating: rating),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.only(
                top: FiraSpacing.sm,
                bottom: FiraSpacing.xs,
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.xs,
                children: [
                  if (onSaveAsSmartCollection != null)
                    OutlinedButton.icon(
                      key: const Key('library_save_smart_collection_btn'),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        onSaveAsSmartCollection();
                      },
                      icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                      label: Text(
                        facetL10n(
                          locale,
                          en: 'Save Smart Collection',
                          zhHans: '保存为智能片单',
                          zhHant: '儲存為智慧片單',
                          ja: 'スマートコレクション保存',
                        ),
                      ),
                    ),
                  TextButton(
                    key: const Key('library_sheet_clear_filters_btn'),
                    onPressed: () {
                      setSheetState(() {
                        localHdr = false;
                        localGenre = null;
                        localYear = LibraryYearRange.all;
                        localFacets = const LibraryFacetFilter();
                      });
                      onClearFilters();
                    },
                    child: Text(l10n.commonClear),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text(
                      facetL10n(
                        locale,
                        en: 'Done',
                        zhHans: '完成',
                        zhHant: '完成',
                        ja: '完了',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// Horizontal strip of removable active filter chips with 1-tap Reset.
class LibraryActiveFacetChipsStrip extends StatelessWidget {
  const LibraryActiveFacetChipsStrip({
    super.key,
    required this.facets,
    required this.selectedGenre,
    required this.yearRange,
    required this.hdrOnly,
    required this.onUpdateFacets,
    required this.onClearGenre,
    required this.onClearYear,
    required this.onClearHdrOnly,
    required this.onResetAll,
  });

  final LibraryFacetFilter facets;
  final String? selectedGenre;
  final LibraryYearRange yearRange;
  final bool hdrOnly;
  final ValueChanged<LibraryFacetFilter> onUpdateFacets;
  final VoidCallback onClearGenre;
  final VoidCallback onClearYear;
  final VoidCallback onClearHdrOnly;
  final VoidCallback onResetAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;

    final chips = <Widget>[
      if (hdrOnly)
        InputChip(
          key: const Key('active_facet_chip_hdr'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: const Text('HDR / DV'),
          onDeleted: onClearHdrOnly,
        ),
      for (final tier in facets.resolutions)
        InputChip(
          key: Key('active_facet_chip_res_${tier.id}'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(tier.label),
          onDeleted: () => onUpdateFacets(
            facets.copyWith(
              resolutions: toggleFacetInSet(facets.resolutions, tier, false),
            ),
          ),
        ),
      for (final dr in facets.dynamicRanges)
        InputChip(
          key: Key('active_facet_chip_dr_${dr.id}'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(dr.label),
          onDeleted: () => onUpdateFacets(
            facets.copyWith(
              dynamicRanges: toggleFacetInSet(facets.dynamicRanges, dr, false),
            ),
          ),
        ),
      for (final codec in facets.videoCodecs)
        InputChip(
          key: Key('active_facet_chip_codec_${codec.id}'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(codec.label),
          onDeleted: () => onUpdateFacets(
            facets.copyWith(
              videoCodecs: toggleFacetInSet(facets.videoCodecs, codec, false),
            ),
          ),
        ),
      for (final audio in facets.audioSpecs)
        InputChip(
          key: Key('active_facet_chip_audio_${audio.id}'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(audio.label),
          onDeleted: () => onUpdateFacets(
            facets.copyWith(
              audioSpecs: toggleFacetInSet(facets.audioSpecs, audio, false),
            ),
          ),
        ),
      if (facets.matchStatus != LibraryMatchStatusFilter.all)
        InputChip(
          key: Key('active_facet_chip_match_${facets.matchStatus.id}'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(matchStatusLabel(locale, facets.matchStatus)),
          onDeleted: () => onUpdateFacets(
            facets.copyWith(matchStatus: LibraryMatchStatusFilter.all),
          ),
        ),
      if (facets.recognitionStatus != LibraryRecognitionStatusFilter.all)
        InputChip(
          key: Key(
            'active_facet_chip_recognition_${facets.recognitionStatus.id}',
          ),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(recognitionStatusLabel(locale, facets.recognitionStatus)),
          onDeleted: () => onUpdateFacets(
            facets.copyWith(
              recognitionStatus: LibraryRecognitionStatusFilter.all,
            ),
          ),
        ),
      if (facets.watchStatus != LibraryWatchStatusFilter.all)
        InputChip(
          key: Key('active_facet_chip_watch_${facets.watchStatus.id}'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(watchStatusLabel(locale, facets.watchStatus)),
          onDeleted: () => onUpdateFacets(
            facets.copyWith(watchStatus: LibraryWatchStatusFilter.all),
          ),
        ),
      if (facets.minRating != null)
        InputChip(
          key: const Key('active_facet_chip_rating'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text('★ ${facets.minRating!.toStringAsFixed(1)}+'),
          onDeleted: () => onUpdateFacets(facets.copyWith(minRating: null)),
        ),
      if (selectedGenre != null)
        InputChip(
          key: const Key('active_facet_chip_genre'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(selectedGenre!),
          onDeleted: onClearGenre,
        ),
      if (yearRange != LibraryYearRange.all)
        InputChip(
          key: const Key('active_facet_chip_year'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(yearRange.localizedLabel(l10n)),
          onDeleted: onClearYear,
        ),
    ];

    if (chips.isEmpty) return const SizedBox.shrink();

    return SingleChildScrollView(
      key: const Key('library_active_facets_strip'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < chips.length; i++) ...[
            if (i > 0) const SizedBox(width: FiraSpacing.xs),
            chips[i],
          ],
          const SizedBox(width: FiraSpacing.xs),
          ActionChip(
            key: const Key('library_active_facets_reset_btn'),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            avatar: Icon(
              Icons.restart_alt_rounded,
              size: 15,
              color: colors.accent,
            ),
            label: Text(
              facetL10n(
                locale,
                en: 'Reset',
                zhHans: '重置',
                zhHant: '重設',
                ja: 'リセット',
              ),
              style: TextStyle(
                color: colors.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: onResetAll,
          ),
        ],
      ),
    );
  }
}
