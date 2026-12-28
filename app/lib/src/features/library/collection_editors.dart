// Companion editors & rule converters for CollectionsPage (keeps collections_page.dart <= 1000 lines).

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/fira_deep_link.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import '../sources/bluray_folder_opener.dart';
import 'library_facets.dart';

/// Pure Fisher-Yates shuffle returning a new list without mutating [items].
List<T> fisherYatesShuffle<T>(List<T> items, {math.Random? random}) {
  final out = List<T>.of(items);
  if (out.length < 2) return out;
  final rng = random ?? math.Random();
  for (var i = out.length - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final tmp = out[i];
    out[i] = out[j];
    out[j] = tmp;
  }
  return out;
}

/// Filters playable items (`id > 0`), runs Fisher-Yates shuffle into a
/// [FiraPlaybackQueue], resolves the first playable entry, and starts playback.
Future<bool> launchShuffledMediaPlayback(
  BuildContext context,
  WidgetRef ref,
  List<FiraMediaItem> sourceItems, {
  math.Random? random,
  void Function(VideoPlayerPage page)? onLaunchPlayerForTest,
}) async {
  final locale = Localizations.localeOf(context);
  final playable = sourceItems.where((m) => m.id > 0).toList(growable: false);
  if (playable.isEmpty) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          deepLinkLocalized(
            locale,
            en: 'No playable items to shuffle.',
            zhHans: '没有可随机播放的影片。',
            zhHant: '沒有可隨機播放的影片。',
            ja: 'シャッフル再生できる項目がありません。',
          ),
        ),
      ),
    );
    return false;
  }

  final shuffled = fisherYatesShuffle(playable, random: random);
  final core = ref.read(firaCoreProvider);
  FiraPlaybackTarget? resolvedTarget;
  var startIndex = 0;
  for (var i = 0; i < shuffled.length; i++) {
    try {
      final t = await core.resolvePlayback(shuffled[i].id);
      if (t != null) {
        resolvedTarget = t;
        startIndex = i;
        break;
      }
    } catch (_) {}
  }

  if (!context.mounted) return false;
  if (resolvedTarget == null) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).mediaPlaybackUnavailable)),
    );
    return false;
  }
  if (onLaunchPlayerForTest == null &&
      await tryOpenLocalOpticalDiscForTarget(
        context,
        target: resolvedTarget,
        ref: ref,
        mediaItemId: shuffled[startIndex].id,
      )) {
    return true;
  }
  if (!context.mounted) return false;
  final activeProfileId = ref.read(activeFamilyProfileProvider).asData?.value.id;
  final targetWithProfile =
      (resolvedTarget.profileId == null && activeProfileId != null)
          ? resolvedTarget.copyWith(profileId: activeProfileId)
          : resolvedTarget;
  final queue = FiraPlaybackQueue(items: shuffled, currentIndex: startIndex);
  final playerPage = VideoPlayerPage(target: targetWithProfile, queue: queue);
  if (onLaunchPlayerForTest != null) {
    onLaunchPlayerForTest(playerPage);
    return true;
  }
  await Navigator.of(context).push(FiraCinemaPageRoute<void>(builder: (_) => playerPage));
  return true;
}

/// Applies a saved ID order to [items], preserving relative order of unseen items.
List<T> applySavedIdOrder<T>(
  List<T> items,
  List<int> savedOrder,
  int Function(T) idOf,
) {
  if (savedOrder.isEmpty || items.length < 2) return List<T>.of(items);
  final rank = <int, int>{};
  for (var i = 0; i < savedOrder.length; i++) {
    rank.putIfAbsent(savedOrder[i], () => i);
  }
  final indexed = items.indexed.toList();
  indexed.sort((a, b) {
    final ra = rank[idOf(a.$2)];
    final rb = rank[idOf(b.$2)];
    if (ra != null && rb != null) return ra.compareTo(rb);
    if (ra != null) return -1;
    if (rb != null) return 1;
    return a.$1.compareTo(b.$1);
  });
  return [for (final entry in indexed) entry.$2];
}

/// Decodes a persisted JSON array of integer IDs for custom list ordering.
List<int> decodeCollectionOrderIds(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [
        for (final entry in decoded)
          if (entry is num) entry.toInt(),
      ];
    }
  } catch (_) {}
  return const [];
}

/// Converts a client-side [LibrarySmartCollectionRule] (`library.smart_collections_json`)
/// into the Rust SQLite `SmartCollectionRules` JSON map used by unified DB smart collections.
Map<String, Object?> smartCollectionRulesFromLibraryFilter(
  LibrarySmartCollectionRule rule,
) {
  String? resolution;
  if (rule.facets.resolutions.contains(LibraryResolutionTier.uhd4k)) {
    resolution = '4K';
  } else if (rule.facets.resolutions.contains(LibraryResolutionTier.fhd1080p)) {
    resolution = '1080p';
  } else if (rule.facets.resolutions.contains(LibraryResolutionTier.hd720p)) {
    resolution = '720p';
  }
  final hdrOnly = rule.facets.dynamicRanges.any(
    (d) => d != LibraryDynamicRange.sdr,
  );
  final minYear = rule.yearRange.minYear;
  final minRating = rule.facets.minRating;
  return <String, Object?>{
    if (rule.kind != null && rule.kind!.isNotEmpty && rule.kind != 'all')
      'kind': rule.kind,
    'unwatched_only':
        rule.facets.watchStatus == LibraryWatchStatusFilter.unwatched,
    'favorites_only': rule.favoritesOnly,
    'hdr_only': hdrOnly,
    'resolution': ?resolution,
    'min_rating': ?minRating,
    'min_year': ?minYear,
    'sort_by': minRating != null ? 'rating_desc' : 'added_desc',
    'limit': 120,
  };
}

/// Dialog for creating or editing a manual collection (name + description).
class ManualCollectionEditorDialog extends StatefulWidget {
  const ManualCollectionEditorDialog({
    super.key,
    required this.l10n,
    this.existing,
  });

  final AppLocalizations l10n;
  final FiraCollectionSummary? existing;

  @override
  State<ManualCollectionEditorDialog> createState() =>
      _ManualCollectionEditorDialogState();
}

class _ManualCollectionEditorDialogState
    extends State<ManualCollectionEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _descCtrl = TextEditingController(text: widget.existing?.description ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final locale = Localizations.localeOf(context);
    final isEdit = widget.existing != null;
    return AlertDialog(
      key: const Key('manual_collection_dialog'),
      title: Text(
        isEdit
            ? deepLinkLocalized(
                locale,
                en: 'Edit Collection',
                zhHans: '编辑片单',
                zhHant: '編輯片單',
                ja: 'コレクションを編集',
              )
            : l10n.collectionsNewManual,
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('manual_collection_name_field'),
              controller: _nameCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.collectionsNameLabel,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('manual_collection_desc_field'),
              controller: _descCtrl,
              decoration: InputDecoration(
                labelText: l10n.collectionsDescLabel,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          key: const Key('manual_collection_save_btn'),
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) return;
            Navigator.of(context).pop((name, _descCtrl.text.trim()));
          },
          child: Text(l10n.connectSave),
        ),
      ],
    );
  }
}

/// Dialog for creating or editing a rule-driven Smart Collection.
class SmartCollectionEditorDialog extends StatefulWidget {
  const SmartCollectionEditorDialog({
    super.key,
    required this.l10n,
    this.existing,
  });

  final AppLocalizations l10n;
  final FiraCollectionSummary? existing;

  @override
  State<SmartCollectionEditorDialog> createState() =>
      _SmartCollectionEditorDialogState();
}

class _SmartCollectionEditorDialogState
    extends State<SmartCollectionEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  String? _kind;
  bool _unwatchedOnly = false;
  bool _favoritesOnly = false;
  bool _hdrOnly = false;
  bool _only4k = false;
  double? _minRating;
  int? _minYear;
  int? _recentDays;
  String _sortBy = 'added_desc';
  int _limit = 120;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameCtrl = TextEditingController(text: existing?.name ?? '');
    _descCtrl = TextEditingController(text: existing?.description ?? '');
    final raw = existing?.smartRulesJson;
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final kindStr = decoded['kind']?.toString().trim();
          if (kindStr == 'movie' || kindStr == 'series') _kind = kindStr;
          _unwatchedOnly = decoded['unwatched_only'] == true;
          _favoritesOnly = decoded['favorites_only'] == true;
          _hdrOnly = decoded['hdr_only'] == true;
          _only4k =
              (decoded['resolution']?.toString().toUpperCase() ?? '') == '4K';
          _minRating = (decoded['min_rating'] as num?)?.toDouble();
          _minYear = (decoded['min_year'] as num?)?.toInt();
          _recentDays = (decoded['added_within_days'] as num?)?.toInt();
          final sortStr = decoded['sort_by']?.toString().trim();
          if (sortStr != null && sortStr.isNotEmpty) _sortBy = sortStr;
          final lim = (decoded['limit'] as num?)?.toInt();
          if (lim != null && lim > 0) _limit = lim;
        }
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _applyPreset({
    required String name,
    bool unwatched = false,
    bool hdr = false,
    bool only4k = false,
    double? rating,
    int? days,
  }) => setState(() {
    _nameCtrl.text = name;
    _kind = null;
    _unwatchedOnly = unwatched;
    _favoritesOnly = false;
    _hdrOnly = hdr;
    _only4k = only4k;
    _minRating = rating;
    _recentDays = days;
    _sortBy = rating != null ? 'rating_desc' : 'added_desc';
  });

  Widget _ruleSwitch(String title, bool value, ValueChanged<bool> onChanged) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(title),
        value: value,
        onChanged: onChanged,
      );

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final locale = Localizations.localeOf(context);
    final isEdit = widget.existing != null;
    return AlertDialog(
      key: const Key('smart_collection_dialog'),
      title: Text(
        isEdit
            ? deepLinkLocalized(
                locale,
                en: 'Edit Smart Collection',
                zhHans: '编辑智能片单',
                zhHant: '編輯智慧片單',
                ja: 'スマートコレクションを編集',
              )
            : l10n.collectionsNewSmart,
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  ActionChip(
                    label: Text(l10n.collectionsPreset4kUnwatched),
                    onPressed: () => _applyPreset(
                      name: l10n.collectionsPreset4kUnwatched,
                      unwatched: true,
                      hdr: true,
                      only4k: true,
                    ),
                  ),
                  ActionChip(
                    label: Text(l10n.collectionsPresetTopRated),
                    onPressed: () => _applyPreset(
                      name: l10n.collectionsPresetTopRated,
                      rating: 8.0,
                    ),
                  ),
                  ActionChip(
                    label: Text(l10n.collectionsPresetRecent),
                    onPressed: () => _applyPreset(
                      name: l10n.collectionsPresetRecent,
                      days: 7,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.md),
              TextField(
                key: const Key('smart_collection_name_field'),
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: l10n.collectionsNameLabel,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('smart_collection_desc_field'),
                controller: _descCtrl,
                decoration: InputDecoration(
                  labelText: l10n.collectionsDescLabel,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  ChoiceChip(
                    label: Text(
                      deepLinkLocalized(
                        locale,
                        en: 'All',
                        zhHans: '全部',
                        zhHant: '全部',
                        ja: 'すべて',
                      ),
                    ),
                    selected: _kind == null,
                    onSelected: (_) => setState(() => _kind = null),
                  ),
                  ChoiceChip(
                    label: Text(
                      deepLinkLocalized(
                        locale,
                        en: 'Movies',
                        zhHans: '电影',
                        zhHant: '電影',
                        ja: '映画',
                      ),
                    ),
                    selected: _kind == 'movie',
                    onSelected: (_) => setState(() => _kind = 'movie'),
                  ),
                  ChoiceChip(
                    label: Text(
                      deepLinkLocalized(
                        locale,
                        en: 'Series',
                        zhHans: '剧集',
                        zhHant: '影集',
                        ja: 'シリーズ',
                      ),
                    ),
                    selected: _kind == 'series',
                    onSelected: (_) => setState(() => _kind = 'series'),
                  ),
                ],
              ),
              _ruleSwitch(
                l10n.collectionsRuleUnwatched,
                _unwatchedOnly,
                (v) => setState(() => _unwatchedOnly = v),
              ),
              _ruleSwitch(
                l10n.collectionsRuleFavorites,
                _favoritesOnly,
                (v) => setState(() => _favoritesOnly = v),
              ),
              _ruleSwitch(
                l10n.collectionsRule4k,
                _only4k,
                (v) => setState(() => _only4k = v),
              ),
              _ruleSwitch(
                l10n.collectionsRuleHdr,
                _hdrOnly,
                (v) => setState(() => _hdrOnly = v),
              ),
              _ruleSwitch(
                l10n.collectionsRuleMinRating,
                _minRating != null,
                (v) => setState(() => _minRating = v ? 8.0 : null),
              ),
              _ruleSwitch(
                l10n.collectionsRuleRecentDays,
                _recentDays != null,
                (v) => setState(() => _recentDays = v ? 7 : null),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          key: const Key('smart_collection_save_btn'),
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) return;
            Navigator.of(context).pop((name, _descCtrl.text.trim(), <String, Object?>{
              'kind': ?_kind,
              'unwatched_only': _unwatchedOnly,
              'favorites_only': _favoritesOnly,
              'hdr_only': _hdrOnly,
              if (_only4k) 'resolution': '4K',
              'min_rating': ?_minRating,
              'min_year': ?_minYear,
              'added_within_days': ?_recentDays,
              'sort_by': _minRating != null && _sortBy == 'added_desc'
                  ? 'rating_desc'
                  : _sortBy,
              'limit': _limit,
            }));
          },
          child: Text(l10n.connectSave),
        ),
      ],
    );
  }
}
