// Zero-network horizontal Pinyin-initial & local-title suggestion capsules.
// Powered strictly by FirePlayer's local Rust Pinyin index results and local search history.
// Contains ZERO external HTTP calls or third-party suggestion APIs.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';

/// Provenance of a local suggestion capsule.
enum PinyinSuggestionSource {
  /// Matched from the user's local library (including Rust Pinyin-initial matching).
  localLibrary,

  /// Matched from or surfaced from local search history.
  localHistory,
}

/// One focusable suggestion capsule item.
@immutable
class PinyinSuggestionItem {
  const PinyinSuggestionItem({
    required this.label,
    required this.query,
    required this.source,
    this.itemId,
    this.subtitle,
  });

  final String label;
  final String query;
  final PinyinSuggestionSource source;
  final int? itemId;
  final String? subtitle;
}

bool _containsCjkOrKana(String text) {
  for (final r in text.runes) {
    if ((r >= 0x3040 && r <= 0x30FF) ||
        (r >= 0x3400 && r <= 0x4DBF) ||
        (r >= 0x4E00 && r <= 0x9FFF) ||
        (r >= 0xF900 && r <= 0xFAFF) ||
        (r >= 0xAC00 && r <= 0xD7AF)) {
      return true;
    }
  }
  return false;
}

/// Builds deduplicated local suggestion capsules from local Rust search results
/// and local search history. Performs zero network requests.
///
/// When [visibleLibraryIds] is provided, non-CJK library titles that already
/// contain a non-CJK [query] verbatim AND are currently visible in the results
/// grid are suppressed so the bar does not duplicate visible cards right below.
List<PinyinSuggestionItem> buildLocalPinyinSuggestions({
  required String query,
  required List<FiraMediaItem> libraryResults,
  required List<String> recentHistory,
  Set<int> visibleLibraryIds = const <int>{},
  int maxItems = 10,
}) {
  final needle = query.trim().toLowerCase();
  final queryHasCjk = _containsCjkOrKana(needle);
  final out = <PinyinSuggestionItem>[];
  final seen = <String>{};

  // 1) Local library titles returned by Rust's local Pinyin/title search index.
  for (final item in libraryResults) {
    final title = item.title.trim();
    if (title.isEmpty) continue;
    final key = title.toLowerCase();
    if (needle.isNotEmpty && key == needle) continue;
    if (!queryHasCjk &&
        needle.isNotEmpty &&
        visibleLibraryIds.contains(item.id) &&
        !_containsCjkOrKana(title) &&
        key.contains(needle)) {
      continue;
    }
    if (!seen.add(key)) continue;
    out.add(
      PinyinSuggestionItem(
        label: title,
        query: title,
        source: PinyinSuggestionSource.localLibrary,
        itemId: item.id,
        subtitle: item.year != null ? '${item.year}' : null,
      ),
    );
    if (out.length >= maxItems) return out;
  }

  // 2) Local search history entries matching the current query prefix/substring.
  for (final raw in recentHistory) {
    final entry = raw.trim();
    if (entry.isEmpty) continue;
    final key = entry.toLowerCase();
    if (needle.isNotEmpty && !key.contains(needle)) continue;
    if (needle.isNotEmpty && key == needle) continue;
    if (!seen.add(key)) continue;
    out.add(
      PinyinSuggestionItem(
        label: entry,
        query: entry,
        source: PinyinSuggestionSource.localHistory,
      ),
    );
    if (out.length >= maxItems) return out;
  }

  return out;
}

/// Horizontal D-Pad focusable capsule strip displaying local Pinyin & history suggestions.
class PinyinSuggestionBar extends StatelessWidget {
  const PinyinSuggestionBar({
    super.key,
    required this.suggestions,
    required this.onSelectSuggestion,
    this.label,
    this.padding = const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
  });

  final List<PinyinSuggestionItem> suggestions;
  final ValueChanged<PinyinSuggestionItem> onSelectSuggestion;

  /// Optional accessible header/prefix label (defaults to localized `searchPinyinSuggestionsLabel`).
  final String? label;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isTv = context.uiProfile.isTv;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final resolvedLabel =
        label ?? l10n?.searchPinyinSuggestionsLabel ?? 'Local Suggestions';

    return AnimatedSize(
      duration: disableAnim ? Duration.zero : FiraDurations.fast,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: suggestions.isEmpty
          ? const SizedBox.shrink()
          : Semantics(
              container: true,
              label: resolvedLabel,
              child: SizedBox(
                key: const Key('pinyin_suggestion_bar'),
                height: isTv ? 48 : 46,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: padding,
                  itemCount: suggestions.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: FiraSpacing.xs + 2),
                  itemBuilder: (context, index) {
                    final item = suggestions[index];
                    return _PinyinSuggestionCapsule(
                      item: item,
                      isTv: isTv,
                      index: index,
                      colors: colors,
                      textTheme: textTheme,
                      onActivate: () => onSelectSuggestion(item),
                    );
                  },
                ),
              ),
            ),
    );
  }
}

class _PinyinSuggestionCapsule extends StatelessWidget {
  const _PinyinSuggestionCapsule({
    required this.item,
    required this.isTv,
    required this.index,
    required this.colors,
    required this.textTheme,
    required this.onActivate,
  });

  final PinyinSuggestionItem item;
  final bool isTv;
  final int index;
  final FiraColors colors;
  final TextTheme textTheme;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final isHistory = item.source == PinyinSuggestionSource.localHistory;
    final iconData = isHistory
        ? Icons.history_rounded
        : Icons.auto_awesome_rounded;

    return TvFocusableCard(
      key: Key('pinyin_suggestion_capsule_$index'),
      onActivate: onActivate,
      borderRadius: FiraRadius.pill,
      focusedScale: isTv ? 1.05 : 1.02,
      useGoldRing: isTv,
      semanticLabel: item.label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: EdgeInsets.symmetric(
          horizontal: isTv ? FiraSpacing.md : FiraSpacing.sm + 4,
          vertical: FiraSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          border: Border.all(
            color: colors.hairlineBorder,
            width: 0.85,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              iconData,
              size: isTv ? 16 : 14,
              color: isHistory ? colors.onSurfaceVariant : colors.accent,
            ),
            const SizedBox(width: FiraSpacing.xs + 2),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isTv ? 240 : 180),
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (isTv ? textTheme.bodyMedium : textTheme.bodySmall)
                    ?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            if (item.subtitle != null && item.subtitle!.trim().isNotEmpty) ...[
              const SizedBox(width: FiraSpacing.xs),
              Text(
                item.subtitle!.trim(),
                style: textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
