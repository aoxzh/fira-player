// Data models & helper presentation widgets extracted from `fix_match_dialog.dart`
// to keep both files well under 800 lines with uniform Obsidian Cinema styling.

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'media_detail_hero.dart';

/// Parsed external metadata identifier (`tmdb` / `bangumi` / `imdb`).
@immutable
class ParsedExternalMatchId {
  const ParsedExternalMatchId({
    required this.provider,
    required this.providerId,
  });

  final String provider;
  final String providerId;

  String get displayLabel => '${provider.toUpperCase()} · $providerId';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ParsedExternalMatchId &&
          provider == other.provider &&
          providerId == other.providerId;

  @override
  int get hashCode => Object.hash(provider, providerId);
}

/// Frozen FFI command key signaling Rust core that the very next manual
/// match/enrich action has explicit user opt-in to overwrite local NFO/artwork.
const String kManualOverwriteNextSettingKey =
    '__fira_cmd__:enrich:set_manual_overwrite_next';

/// Result returned when a user binds a match inside `FixMatchDialog`.
@immutable
class FixMatchResult {
  const FixMatchResult({
    required this.provider,
    required this.providerId,
    required this.title,
    this.year,
    this.candidateId,
    this.mediaKind,
    this.nfoWritten = false,
    this.overwriteLocal = false,
  });

  final String provider;
  final String providerId;
  final String title;
  final int? year;
  final int? candidateId;
  final String? mediaKind;
  final bool nfoWritten;
  final bool overwriteLocal;
}

/// Parses a user-entered TMDB ID, Bangumi ID, IMDb ID (`tt...`), or URL.
ParsedExternalMatchId? parseDirectMatchId(
  String raw, {
  String preferredProvider = 'tmdb',
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final imdb = RegExp(
    r'(?:imdb(?:\.com/title/)?[:/]*)?(tt\d{5,12})',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (imdb != null) {
    return ParsedExternalMatchId(
      provider: 'imdb',
      providerId: imdb.group(1)!.toLowerCase(),
    );
  }
  final tmdb = RegExp(
    r'(?:tmdb[:/]+|themoviedb\.org/(?:movie|tv)/)(\d{1,10})',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (tmdb != null) {
    return ParsedExternalMatchId(provider: 'tmdb', providerId: tmdb.group(1)!);
  }
  final bgm = RegExp(
    r'(?:(?:bangumi|bgm)[:/]+|(?:bgm\.tv|bangumi\.tv)/subject/)(\d{1,10})',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (bgm != null) {
    return ParsedExternalMatchId(
      provider: 'bangumi',
      providerId: bgm.group(1)!,
    );
  }
  if (RegExp(r'^\d{1,10}$').hasMatch(trimmed)) {
    final normalized = preferredProvider.toLowerCase();
    if (normalized == 'bangumi' || normalized == 'tmdb') {
      return ParsedExternalMatchId(provider: normalized, providerId: trimmed);
    }
  }
  return null;
}

/// Shared media kind selector (`movie` / `series` / `anime`), optional provider
/// filter, and whole-series / `.nfo` export options inside `FixMatchDialog`.
class FixMatchOptionsBar extends StatelessWidget {
  const FixMatchOptionsBar({
    super.key,
    required this.targetKind,
    required this.includeProviderFilter,
    required this.searchProvider,
    required this.isSeriesTarget,
    required this.applyToSeries,
    required this.writeNfo,
    this.overwriteLocal = false,
    required this.kindLabel,
    required this.onSelectKind,
    required this.onSelectProvider,
    required this.onToggleApplyToSeries,
    required this.onToggleWriteNfo,
    this.onToggleOverwriteLocal,
  });

  final String targetKind;
  final bool includeProviderFilter;
  final String? searchProvider;
  final bool isSeriesTarget;
  final bool applyToSeries;
  final bool writeNfo;
  final bool overwriteLocal;
  final String Function(String kind) kindLabel;
  final ValueChanged<String> onSelectKind;
  final ValueChanged<String?> onSelectProvider;
  final ValueChanged<bool> onToggleApplyToSeries;
  final ValueChanged<bool> onToggleWriteNfo;
  final ValueChanged<bool>? onToggleOverwriteLocal;

  String _overwriteLocalLabel(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode.toLowerCase()) {
      'zh' when isHant => '覆寫本地 NFO 與本地圖片',
      'zh' => '覆写本地 NFO 与本地图片',
      'ja' => 'ローカル NFO と画像を上書き',
      _ => 'Overwrite local NFO & artwork',
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs + 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final kind in const ['movie', 'series', 'anime'])
              ChoiceChip(
                key: Key('fix_match_kind_$kind'),
                visualDensity: VisualDensity.compact,
                label: Text(kindLabel(kind)),
                selected: targetKind == kind,
                onSelected: (_) => onSelectKind(kind),
              ),
            if (includeProviderFilter) ...[
              SizedBox(
                height: 18,
                child: VerticalDivider(
                  width: FiraSpacing.sm,
                  color: colors.hairlineBorder,
                ),
              ),
              for (final entry in <(String?, String, String)>[
                (null, 'all', l10n.libraryAll),
                ('tmdb', 'tmdb', 'TMDb'),
                ('bangumi', 'bangumi', 'Bangumi'),
                ('itunes', 'itunes', 'iTunes'),
              ])
                ChoiceChip(
                  key: Key('fix_match_search_provider_${entry.$2}'),
                  visualDensity: VisualDensity.compact,
                  label: Text(entry.$3),
                  selected: searchProvider == entry.$1,
                  onSelected: (_) => onSelectProvider(entry.$1),
                ),
            ],
          ],
        ),
        const SizedBox(height: FiraSpacing.xs + 2),
        Wrap(
          spacing: FiraSpacing.md,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (isSeriesTarget)
              _FixMatchCheckboxOption(
                key: const Key('fix_match_apply_series_toggle'),
                value: applyToSeries,
                label: l10n.fixMatchApplyToSeries,
                onChanged: onToggleApplyToSeries,
              ),
            _FixMatchCheckboxOption(
              key: const Key('fix_match_write_nfo_toggle'),
              value: writeNfo,
              label: l10n.fixMatchWriteNfoArtwork,
              onChanged: onToggleWriteNfo,
            ),
            if (onToggleOverwriteLocal != null)
              _FixMatchCheckboxOption(
                key: const Key('fix_match_overwrite_local_toggle'),
                value: overwriteLocal,
                label: _overwriteLocalLabel(context),
                onChanged: onToggleOverwriteLocal!,
              ),
          ],
        ),
      ],
    );
  }
}

class _FixMatchCheckboxOption extends StatelessWidget {
  const _FixMatchCheckboxOption({
    super.key,
    required this.value,
    required this.label,
    required this.onChanged,
  });

  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(FiraRadius.tag),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: FiraSpacing.xs + 2),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.firaColors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Candidate result card obeying the Obsidian Cinema 2-badge budget.
class FixMatchCandidateCard extends StatelessWidget {
  const FixMatchCandidateCard({
    super.key,
    required this.bindKey,
    required this.busy,
    required this.disabled,
    required this.provider,
    required this.mediaKindLabel,
    required this.title,
    required this.originalTitle,
    required this.year,
    required this.overview,
    required this.rating,
    required this.posterUrl,
    required this.confidence,
    required this.onBind,
  });

  final Key bindKey;
  final bool busy;
  final bool disabled;
  final String provider;
  final String mediaKindLabel;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? overview;
  final double? rating;
  final String? posterUrl;
  final double confidence;
  final VoidCallback onBind;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final pct = (confidence * 100).round().clamp(0, 100);

    return FiraSurfaceCard(
      backgroundColor: colors.surfaceVariant,
      padding: const EdgeInsets.all(FiraSpacing.md),
      onTap: disabled ? null : onBind,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(FiraRadius.tag),
            child: SizedBox(
              width: 48,
              height: 72,
              child: MediaDetailArtwork(
                path: posterUrl,
                seed: title,
                isBackdrop: false,
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: FiraSpacing.xs + 2,
                  runSpacing: FiraSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FiraMetaTag(label: provider.toUpperCase()),
                    FiraMetaTag(
                      label: '$pct%',
                      tone: pct >= 85
                          ? FiraMetaTagTone.success
                          : FiraMetaTagTone.neutral,
                    ),
                    Text(
                      mediaKindLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (rating != null && rating! > 0)
                      Text(
                        '★ ${rating!.toStringAsFixed(1)}',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.flameGold,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs + 2),
                Text(
                  year != null ? '$title ($year)' : title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (originalTitle != null &&
                    originalTitle!.trim().isNotEmpty &&
                    originalTitle != title)
                  Text(
                    originalTitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (overview != null && overview!.trim().isNotEmpty) ...[
                  const SizedBox(height: FiraSpacing.xs),
                  Text(
                    overview!.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
                const SizedBox(height: FiraSpacing.sm + 2),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    key: bindKey,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: disabled ? null : onBind,
                    icon: busy
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded, size: 16),
                    label: Text(l10n.fixMatchBindMatch),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Direct external ID binding form tab inside `FixMatchDialog`.
class FixMatchDirectIdForm extends StatelessWidget {
  const FixMatchDirectIdForm({
    super.key,
    required this.idProvider,
    required this.idController,
    required this.optionsBar,
    required this.onSelectProvider,
    required this.onIdChanged,
    required this.onPasteFromClipboard,
    required this.onSubmit,
  });

  final String idProvider;
  final TextEditingController idController;
  final Widget optionsBar;
  final ValueChanged<String> onSelectProvider;
  final ValueChanged<String> onIdChanged;
  final VoidCallback onPasteFromClipboard;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final parsed = parseDirectMatchId(
      idController.text,
      preferredProvider: idProvider,
    );
    final hintText = switch (idProvider) {
      'bangumi' => '400602 / bgm:400602',
      'imdb' => 'tt1375666',
      _ => '27205 / tmdb:27205',
    };

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FiraSectionHeader(title: l10n.fixMatchMetadataSource),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs + 2,
            children: [
              for (final entry in const [
                ('tmdb', 'TMDB ID'),
                ('bangumi', 'Bangumi ID'),
                ('imdb', 'IMDb ID (tt...)'),
              ])
                ChoiceChip(
                  key: Key('fix_match_provider_${entry.$1}'),
                  label: Text(entry.$2),
                  selected: idProvider == entry.$1,
                  onSelected: (_) => onSelectProvider(entry.$1),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          TextField(
            key: const Key('fix_match_id_field'),
            controller: idController,
            onChanged: onIdChanged,
            onSubmitted: (_) => onSubmit(),
            decoration: InputDecoration(
              labelText: l10n.fixMatchPasteIdLabel,
              hintText: hintText,
              suffixIcon: IconButton(
                tooltip: l10n.openUrlPasteTooltip,
                onPressed: onPasteFromClipboard,
                icon: const Icon(Icons.content_paste_rounded, size: 18),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          if (parsed != null)
            FiraMetaTag(
              key: const Key('fix_match_parsed_id_badge'),
              icon: Icons.verified_rounded,
              label: parsed.displayLabel,
              tone: FiraMetaTagTone.success,
            )
          else
            Text(
              l10n.fixMatchIdHelperText,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          const SizedBox(height: FiraSpacing.md),
          optionsBar,
        ],
      ),
    );
  }
}
