// Watchlist and Watch History discovery tab sections for `OnlineAnimePage`.
// Extracted from `online_anime_cards.dart` to keep every feature file well under
// the 1000-line architecture guard limit.

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'anime_hover_card.dart';
import 'kazumi_rule_service.dart';
import 'online_anime_cards.dart';

/// Clean 4-locale lookup helper for Online Anime UI labels.
String animeCardLocalizedText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  return switch (locale.languageCode) {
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

/// Localized label helper for all 4 Kazumi watchlist statuses.
String kazumiWatchStatusLabel(
  KazumiWatchStatus status,
  AppLocalizations l10n,
  bool isZh, {
  Locale? locale,
}) => switch (status) {
  KazumiWatchStatus.watching => l10n.animeStatusWatching,
  KazumiWatchStatus.planToWatch => l10n.animeStatusPlan,
  KazumiWatchStatus.completed => l10n.animeStatusCompleted,
  KazumiWatchStatus.onHold => animeCardLocalizedText(
    locale ??
        switch (isZh) {
          true => const Locale('zh'),
          false => const Locale('en'),
        },
    en: 'On Hold',
    zhHans: '搁置',
    zhHant: '擱置',
    ja: '一時停止',
  ),
};

/// Tab 3: Watchlist ("我的追番") with status filters (`全部 / 在看 / 想看 / 看过 / 搁置`).
class AnimeWatchlistSection extends StatelessWidget {
  const AnimeWatchlistSection({
    super.key,
    required this.records,
    required this.rules,
    required this.selectedStatus,
    required this.onSelectStatus,
    required this.onChangeStatus,
    required this.onOpenRecord,
    this.onFallbackSearch,
  });

  final List<KazumiWatchRecord> records;
  final List<KazumiRuleModel> rules;
  final KazumiWatchStatus? selectedStatus;
  final ValueChanged<KazumiWatchStatus?> onSelectStatus;
  final void Function(KazumiWatchRecord record, KazumiWatchStatus next)
  onChangeStatus;
  final void Function(KazumiRuleModel rule, KazumiWatchRecord record)
  onOpenRecord;
  final ValueChanged<KazumiWatchRecord>? onFallbackSearch;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final filtered = selectedStatus == null
        ? records
        : records
              .where((r) => r.watchStatus == selectedStatus)
              .toList(growable: false);

    String statusLabel(KazumiWatchStatus status) => kazumiWatchStatusLabel(
      status,
      l10n,
      locale.languageCode.startsWith('zh'),
      locale: locale,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: Text(l10n.animeStatusAll),
                selected: selectedStatus == null,
                onSelected: (_) => onSelectStatus(null),
              ),
              for (final st in KazumiWatchStatus.values) ...[
                const SizedBox(width: FiraSpacing.xs),
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(statusLabel(st)),
                  selected: selectedStatus == st,
                  onSelected: (_) => onSelectStatus(st),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xl),
            child: Text(
              l10n.animeWatchlistEmpty,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = FiraSpacing.md;
              final maxW = constraints.maxWidth;
              final cols = ((maxW + spacing) / (288 + spacing))
                  .floor()
                  .clamp(1, 4);
              final cardW = (maxW - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final rec in filtered)
                    _WatchlistTile(
                      width: cardW,
                      record: rec,
                      rule: rules
                          .where((r) => r.name == rec.ruleName)
                          .firstOrNull,
                      statusLabel: statusLabel(rec.watchStatus),
                      allStatusLabel: statusLabel,
                      onOpen: (rule) => onOpenRecord(rule, rec),
                      onFallbackSearch: onFallbackSearch == null
                          ? null
                          : () => onFallbackSearch!(rec),
                      onChangeStatus: (st) => onChangeStatus(rec, st),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _WatchlistTile extends StatelessWidget {
  const _WatchlistTile({
    required this.width,
    required this.record,
    required this.rule,
    required this.statusLabel,
    required this.allStatusLabel,
    required this.onOpen,
    this.onFallbackSearch,
    required this.onChangeStatus,
  });

  final double width;
  final KazumiWatchRecord record;
  final KazumiRuleModel? rule;
  final String statusLabel;
  final String Function(KazumiWatchStatus) allStatusLabel;
  final ValueChanged<KazumiRuleModel> onOpen;
  final VoidCallback? onFallbackSearch;
  final ValueChanged<KazumiWatchStatus> onChangeStatus;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      width: width,
      child: AnimeHoverSurfaceCard(
        padding: const EdgeInsets.all(FiraSpacing.sm),
        onTap: rule != null ? () => onOpen(rule!) : onFallbackSearch,
        child: Row(
          children: [
            AnimeSmallPosterThumb(
              url: record.coverUrl,
              width: 56,
              height: 84,
            ),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      record.ruleName,
                      if (record.lastEpisodeName.isNotEmpty)
                        record.lastEpisodeName,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.xs),
                  PopupMenuButton<KazumiWatchStatus>(
                    initialValue: record.watchStatus,
                    onSelected: onChangeStatus,
                    itemBuilder: (_) => [
                      for (final st in KazumiWatchStatus.values)
                        PopupMenuItem(
                          value: st,
                          child: Text(allStatusLabel(st)),
                        ),
                    ],
                    child: FiraMetaTag(label: statusLabel),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tab 4: Watch History ("观看历史") sorted by most recently watched with resume info.
class AnimeHistorySection extends StatelessWidget {
  const AnimeHistorySection({
    super.key,
    required this.records,
    required this.rules,
    required this.onOpenRecord,
    this.onFallbackSearch,
  });

  final List<KazumiWatchRecord> records;
  final List<KazumiRuleModel> rules;
  final void Function(KazumiRuleModel rule, KazumiWatchRecord record)
  onOpenRecord;
  final ValueChanged<KazumiWatchRecord>? onFallbackSearch;

  static String _formatPos(int ms) {
    if (ms <= 0) return '';
    final totalSec = ms ~/ 1000;
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final sorted = [...records]
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));

    if (sorted.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xl),
        child: Text(
          animeCardLocalizedText(
            locale,
            en: 'No watch history yet',
            zhHans: '暂无观看历史',
            zhHant: '暫無觀看歷史',
            ja: '視聴履歴はまだありません',
          ),
          style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = FiraSpacing.md;
        final maxW = constraints.maxWidth;
        final cols = ((maxW + spacing) / (288 + spacing)).floor().clamp(1, 4);
        final cardW = (maxW - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final rec in sorted)
              SizedBox(
                width: cardW,
                child: AnimeHoverSurfaceCard(
                  padding: const EdgeInsets.all(FiraSpacing.sm),
                  onTap: () {
                    final rule = rules
                        .where((r) => r.name == rec.ruleName)
                        .firstOrNull;
                    if (rule != null) {
                      onOpenRecord(rule, rec);
                    } else {
                      onFallbackSearch?.call(rec);
                    }
                  },
                  child: Row(
                    children: [
                      AnimeSmallPosterThumb(
                        url: rec.coverUrl,
                        width: 56,
                        height: 84,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rec.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              [
                                rec.ruleName,
                                if (rec.lastEpisodeName.isNotEmpty)
                                  rec.lastEpisodeName,
                                if (_formatPos(rec.lastPositionMs).isNotEmpty)
                                  _formatPos(rec.lastPositionMs),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: FiraSpacing.xs),
                            FiraMetaTag(
                              label: l10n.actionResume,
                              tone: FiraMetaTagTone.accent,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
