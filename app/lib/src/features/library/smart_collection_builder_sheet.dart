// Smart Collection quick-access pill strip and Create/Edit/Delete Rule Builder
// modal sheet (Infuse P1 #8).

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'library_facets.dart';
import 'library_facets_sheet.dart';
import 'library_state.dart';

/// Quick-access strip of saved Smart Collection rule pills + creator button.
class LibrarySmartCollectionsStrip extends StatelessWidget {
  const LibrarySmartCollectionsStrip({
    super.key,
    required this.rules,
    required this.activeRuleId,
    required this.onApplyRule,
    required this.onCreateRule,
    required this.onEditRule,
  });

  final List<LibrarySmartCollectionRule> rules;
  final String? activeRuleId;
  final ValueChanged<LibrarySmartCollectionRule> onApplyRule;
  final VoidCallback onCreateRule;
  final ValueChanged<LibrarySmartCollectionRule> onEditRule;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;

    return SingleChildScrollView(
      key: const Key('library_smart_collections_strip'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final rule in rules) ...[
            InputChip(
              key: Key('smart_collection_pill_${rule.id}'),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              avatar: Icon(
                Icons.auto_awesome_rounded,
                size: 15,
                color: activeRuleId == rule.id
                    ? colors.accent
                    : colors.onSurfaceVariant,
              ),
              label: Text(rule.name),
              selected: activeRuleId == rule.id,
              onSelected: (_) => onApplyRule(rule),
              deleteIcon: const Icon(Icons.edit_outlined, size: 14),
              deleteButtonTooltipMessage: facetL10n(
                locale,
                en: 'Edit smart collection',
                zhHans: '编辑智能片单',
                zhHant: '編輯智慧片單',
                ja: 'スマートコレクションを編集',
              ),
              onDeleted: () => onEditRule(rule),
            ),
            const SizedBox(width: FiraSpacing.xs),
          ],
          ActionChip(
            key: const Key('library_new_smart_collection_btn'),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            avatar: Icon(
              Icons.add_rounded,
              size: 16,
              color: colors.accent,
            ),
            label: Text(
              facetL10n(
                locale,
                en: 'Smart Collection',
                zhHans: '新建智能片单',
                zhHant: '新增智慧片單',
                ja: 'スマートコレクション',
              ),
            ),
            onPressed: onCreateRule,
          ),
        ],
      ),
    );
  }
}

/// Result returned by [showSmartCollectionBuilderSheet].
@immutable
class SmartCollectionBuilderResult {
  const SmartCollectionBuilderResult.save(this.rule) : deletedId = null;
  const SmartCollectionBuilderResult.delete(this.deletedId) : rule = null;

  final LibrarySmartCollectionRule? rule;
  final String? deletedId;
}

/// Opens the Smart Collection / Saved Filter Rule Builder modal to create,
/// edit, or delete a named rule set.
Future<SmartCollectionBuilderResult?> showSmartCollectionBuilderSheet({
  required BuildContext context,
  required List<FiraGenreCount> genres,
  LibrarySmartCollectionRule? existingRule,
  LibrarySmartCollectionRule? initialDraft,
}) {
  final locale = Localizations.localeOf(context);
  final seed =
      existingRule ??
      initialDraft ??
      LibrarySmartCollectionRule(
        id: 'sc_${DateTime.now().microsecondsSinceEpoch}',
        name: '',
      );

  return showFiraAdaptiveSheet<SmartCollectionBuilderResult>(
    context: context,
    title: existingRule != null
        ? facetL10n(
            locale,
            en: 'Edit Smart Collection',
            zhHans: '编辑智能片单规则',
            zhHant: '編輯智慧片單規則',
            ja: 'スマートコレクションを編集',
          )
        : facetL10n(
            locale,
            en: 'New Smart Collection',
            zhHans: '新建智能片单规则',
            zhHant: '新增智慧片單規則',
            ja: '新しいスマートコレクション',
          ),
    maxDialogWidth: 560,
    builder: (ctx) => _SmartCollectionBuilderBody(
      genres: genres,
      seed: seed,
      existingRule: existingRule,
    ),
  );
}

class _SmartCollectionBuilderBody extends StatefulWidget {
  const _SmartCollectionBuilderBody({
    required this.genres,
    required this.seed,
    this.existingRule,
  });

  final List<FiraGenreCount> genres;
  final LibrarySmartCollectionRule seed;
  final LibrarySmartCollectionRule? existingRule;

  @override
  State<_SmartCollectionBuilderBody> createState() =>
      _SmartCollectionBuilderBodyState();
}

class _SmartCollectionBuilderBodyState
    extends State<_SmartCollectionBuilderBody> {
  late final TextEditingController _nameCtrl;
  String? _kind;
  String? _genre;
  late LibraryYearRange _yearRange;
  late bool _favoritesOnly;
  late LibraryFacetFilter _facets;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.seed.name);
    _kind = widget.seed.kind;
    _genre = widget.seed.genre;
    _yearRange = widget.seed.yearRange;
    _favoritesOnly = widget.seed.favoritesOnly;
    _facets = widget.seed.facets;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _applyTemplate(LibrarySmartCollectionRule tpl) {
    setState(() {
      _nameCtrl.text = tpl.name;
      _kind = tpl.kind;
      _genre = tpl.genre;
      _yearRange = tpl.yearRange;
      _favoritesOnly = tpl.favoritesOnly;
      _facets = tpl.facets;
      _nameError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final existingRule = widget.existingRule;

    return Column(
      key: const Key('smart_collection_builder_sheet'),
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
                if (existingRule == null) ...[
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    children: [
                      for (final tpl in kSmartCollectionRuleTemplates)
                        ActionChip(
                          key: Key('smart_collection_tpl_${tpl.id}'),
                          visualDensity: VisualDensity.compact,
                          label: Text(tpl.name),
                          onPressed: () => _applyTemplate(tpl),
                        ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.md),
                ],
                TextField(
                  key: const Key('smart_collection_name_field'),
                  controller: _nameCtrl,
                  decoration: InputDecoration(
                    labelText: l10n.collectionsNameLabel,
                    errorText: _nameError,
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) {
                    if (_nameError != null) setState(() => _nameError = null);
                  },
                ),
                const SizedBox(height: FiraSpacing.md),

                FiraSectionHeader(
                  title: facetL10n(
                    locale,
                    en: 'Media Type',
                    zhHans: '媒体类型',
                    zhHant: '媒體類型',
                    ja: 'メディア種別',
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    for (final entry in <(String?, String)>[
                      (null, l10n.libraryAll),
                      ('movie', l10n.libraryMovies),
                      ('series', l10n.librarySeries),
                      ('anime', l10n.libraryAnime),
                    ])
                      ChoiceChip(
                        key: Key('sc_builder_kind_${entry.$1 ?? 'all'}'),
                        label: Text(entry.$2),
                        selected: _kind == entry.$1,
                        onSelected: (_) => setState(() => _kind = entry.$1),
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
                        key: Key('sc_builder_res_${tier.id}'),
                        label: Text(tier.label),
                        selected: _facets.resolutions.contains(tier),
                        onSelected: (v) => setState(
                          () => _facets = _facets.copyWith(
                            resolutions: toggleFacetInSet(
                              _facets.resolutions,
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
                    for (final dr in LibraryDynamicRange.values)
                      FilterChip(
                        key: Key('sc_builder_dr_${dr.id}'),
                        label: Text(dr.label),
                        selected: _facets.dynamicRanges.contains(dr),
                        onSelected: (v) => setState(
                          () => _facets = _facets.copyWith(
                            dynamicRanges: toggleFacetInSet(
                              _facets.dynamicRanges,
                              dr,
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
                        key: Key('sc_builder_codec_${codec.id}'),
                        label: Text(codec.label),
                        selected: _facets.videoCodecs.contains(codec),
                        onSelected: (v) => setState(
                          () => _facets = _facets.copyWith(
                            videoCodecs: toggleFacetInSet(
                              _facets.videoCodecs,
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
                        key: Key('sc_builder_audio_${audio.id}'),
                        label: Text(audio.label),
                        selected: _facets.audioSpecs.contains(audio),
                        onSelected: (v) => setState(
                          () => _facets = _facets.copyWith(
                            audioSpecs: toggleFacetInSet(
                              _facets.audioSpecs,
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
                    en: 'Watch Status & Favorites',
                    zhHans: '观看状态与收藏',
                    zhHant: '觀看狀態與收藏',
                    ja: '視聴状態・お気に入り',
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    for (final ws in LibraryWatchStatusFilter.values)
                      ChoiceChip(
                        key: Key('sc_builder_watch_${ws.id}'),
                        label: Text(watchStatusLabel(locale, ws)),
                        selected: _facets.watchStatus == ws,
                        onSelected: (_) => setState(
                          () => _facets = _facets.copyWith(watchStatus: ws),
                        ),
                      ),
                    FilterChip(
                      key: const Key('sc_builder_favorites_chip'),
                      label: Text(l10n.libraryFavoritesOnly),
                      selected: _favoritesOnly,
                      onSelected: (v) => setState(() => _favoritesOnly = v),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),

                FiraSectionHeader(
                  title: facetL10n(
                    locale,
                    en: 'Match Status & Rating',
                    zhHans: '匹配状态与评分',
                    zhHant: '匹配狀態與評分',
                    ja: 'マッチ状態・評価',
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    for (final ms in LibraryMatchStatusFilter.values)
                      ChoiceChip(
                        key: Key('sc_builder_match_${ms.id}'),
                        label: Text(matchStatusLabel(locale, ms)),
                        selected: _facets.matchStatus == ms,
                        onSelected: (_) => setState(
                          () => _facets = _facets.copyWith(matchStatus: ms),
                        ),
                      ),
                    for (final rating in <double?>[null, 7.0, 8.0, 9.0])
                      ChoiceChip(
                        key: Key(
                          rating == null
                              ? 'sc_builder_rating_any'
                              : 'sc_builder_rating_${rating.toInt()}',
                        ),
                        label: Text(
                          rating == null
                              ? facetL10n(
                                  locale,
                                  en: 'Any ★',
                                  zhHans: '不限评分',
                                  zhHant: '不限評分',
                                  ja: '評価指定なし',
                                )
                              : '★ ${rating.toStringAsFixed(1)}+',
                        ),
                        selected: _facets.minRating == rating,
                        onSelected: (_) => setState(
                          () => _facets = _facets.copyWith(minRating: rating),
                        ),
                      ),
                  ],
                ),
                if (widget.genres.isNotEmpty) ...[
                  const SizedBox(height: FiraSpacing.md),
                  FiraSectionHeader(title: l10n.libraryGenre),
                  const SizedBox(height: FiraSpacing.xs),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    children: [
                      ChoiceChip(
                        label: Text(l10n.libraryAllGenres),
                        selected: _genre == null,
                        onSelected: (_) => setState(() => _genre = null),
                      ),
                      for (final g in widget.genres)
                        ChoiceChip(
                          label: Text(g.name),
                          selected: _genre == g.name,
                          onSelected: (_) => setState(() => _genre = g.name),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: FiraSpacing.md),
                FiraSectionHeader(title: l10n.libraryYear),
                const SizedBox(height: FiraSpacing.xs),
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    for (final y in LibraryYearRange.values)
                      ChoiceChip(
                        label: Text(y.localizedLabel(l10n)),
                        selected: _yearRange == y,
                        onSelected: (_) => setState(() => _yearRange = y),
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
          child: Row(
            children: [
              if (existingRule != null)
                TextButton.icon(
                  key: const Key('smart_collection_delete_btn'),
                  onPressed: () => Navigator.of(context).pop(
                    SmartCollectionBuilderResult.delete(existingRule.id),
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: Text(
                    facetL10n(
                      locale,
                      en: 'Delete',
                      zhHans: '删除',
                      zhHant: '刪除',
                      ja: '削除',
                    ),
                  ),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.connectCancel),
              ),
              const SizedBox(width: FiraSpacing.sm),
              FilledButton(
                key: const Key('smart_collection_save_btn'),
                onPressed: () {
                  final trimmed = _nameCtrl.text.trim();
                  if (trimmed.isEmpty) {
                    setState(
                      () => _nameError = facetL10n(
                        locale,
                        en: 'Enter a name',
                        zhHans: '请输入片单名称',
                        zhHant: '請輸入片單名稱',
                        ja: '名前を入力してください',
                      ),
                    );
                    return;
                  }
                  Navigator.of(context).pop(
                    SmartCollectionBuilderResult.save(
                      LibrarySmartCollectionRule(
                        id: widget.seed.id,
                        name: trimmed,
                        kind: _kind,
                        genre: _genre,
                        yearRange: _yearRange,
                        favoritesOnly: _favoritesOnly,
                        facets: _facets,
                      ),
                    ),
                  );
                },
                child: Text(l10n.connectSave),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
