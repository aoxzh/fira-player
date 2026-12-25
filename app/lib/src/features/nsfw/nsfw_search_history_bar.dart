// Isolated recent search history chips bar for `NsfwOnlinePanel`.
//
// Displays clickable keyword chips persisted exclusively inside
// `<appSupportDir>/fira_nsfw_online/nsfw_search_history.json` with a 1-tap
// clear control and per-chip delete button.

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

class NsfwSearchHistoryBar extends StatelessWidget {
  const NsfwSearchHistoryBar({
    super.key,
    required this.keywords,
    required this.onSelect,
    required this.onRemove,
    required this.onClearAll,
    required this.gutter,
  });

  final List<String> keywords;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onRemove;
  final VoidCallback onClearAll;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    if (keywords.isEmpty) return const SizedBox.shrink();
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      key: const Key('nsfw_search_history_bar'),
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.history_rounded,
                size: 14,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: FiraSpacing.xs),
              Expanded(
                child: Text(
                  zh ? '私密搜索历史' : 'Recent Searches',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton.icon(
                key: const Key('nsfw_search_history_clear_btn'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.xs,
                    vertical: 2,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onClearAll,
                icon: const Icon(Icons.delete_sweep_outlined, size: 14),
                label: Text(
                  zh ? '清空' : 'Clear',
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xxs),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < keywords.length; i++) ...[
                  if (i > 0) const SizedBox(width: FiraSpacing.xs),
                  InputChip(
                    key: Key('nsfw_search_history_chip_$i'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: Text(
                      keywords[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => onSelect(keywords[i]),
                    onDeleted: () => onRemove(keywords[i]),
                    deleteIcon: const Icon(Icons.close_rounded, size: 14),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
