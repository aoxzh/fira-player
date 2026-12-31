// Multi-person search result cards: horizontal shelf for Grouped view and
// responsive multi-column wrap/grid for the People filter tab.

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_search_rpc_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';

/// Returns the 4-locale display label for a canonical person credit role.
String localizeSearchPersonRole(Locale? locale, String? rawRole) =>
    switch (rawRole?.trim().toLowerCase()) {
      'director' => FiraLocaleText.resolve(
        locale,
        en: 'Director',
        zhHans: '导演',
        zhHant: '導演',
        ja: '監督',
      ),
      'actor' || 'actress' || 'cast' || 'voice' => FiraLocaleText.resolve(
        locale,
        en: 'Actor',
        zhHans: '演员',
        zhHant: '演員',
        ja: '出演',
      ),
      'writer' || 'screenplay' || 'author' => FiraLocaleText.resolve(
        locale,
        en: 'Writer',
        zhHans: '编剧',
        zhHant: '編劇',
        ja: '脚本',
      ),
      'producer' || 'executive producer' => FiraLocaleText.resolve(
        locale,
        en: 'Producer',
        zhHans: '制片',
        zhHant: '製片',
        ja: 'プロデューサー',
      ),
      'studio' || 'company' || 'production' => FiraLocaleText.resolve(
        locale,
        en: 'Studio',
        zhHans: '出品方',
        zhHant: '製作公司',
        ja: 'スタジオ',
      ),
      _ => FiraLocaleText.resolve(
        locale,
        en: 'Crew',
        zhHans: '主创',
        zhHant: '幕後',
        ja: 'スタッフ',
      ),
    };

/// Circular portrait / monogram avatar for a [FiraPersonSearchItem].
class SearchPersonItemAvatar extends StatelessWidget {
  const SearchPersonItemAvatar({
    super.key,
    required this.name,
    this.imagePath,
    this.diameter = 48,
  });

  final String name;
  final String? imagePath;
  final double diameter;

  String _initials(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return (trimmed.length >= 2 ? trimmed.substring(0, 2) : trimmed)
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final path = imagePath?.trim() ?? '';
    final cachePx = (diameter * 3).round();

    Widget fallback() => Container(
      width: diameter,
      height: diameter,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        shape: BoxShape.circle,
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: Text(
        _initials(name),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    if (path.isEmpty) return fallback();
    final isNet = path.startsWith('http://') || path.startsWith('https://');
    return Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: ClipOval(
        child: isNet
            ? Image.network(
                path,
                width: diameter,
                height: diameter,
                fit: BoxFit.cover,
                cacheWidth: cachePx,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => fallback(),
              )
            : Image.file(
                File(path),
                width: diameter,
                height: diameter,
                fit: BoxFit.cover,
                cacheWidth: cachePx,
                errorBuilder: (_, _, _) => fallback(),
              ),
      ),
    );
  }
}

/// Interactive card displaying avatar/monogram, name, primary role badge, and
/// library credit count. Always carries `Key('search_person_${person.id}')`.
class SearchPersonCard extends StatelessWidget {
  const SearchPersonCard({
    super.key,
    required this.person,
    required this.onTap,
    this.width,
  });

  final FiraPersonSearchItem person;
  final VoidCallback onTap;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final locale = Localizations.maybeLocaleOf(context);
    final roleLabel = localizeSearchPersonRole(locale, person.effectivePrimaryRole);

    return SizedBox(
      width: width,
      child: Material(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(FiraRadius.card),
        child: InkWell(
          key: Key('search_person_${person.id}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(FiraRadius.card),
          child: Container(
            padding: const EdgeInsets.all(FiraSpacing.sm + 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FiraRadius.card),
              border: Border.all(color: colors.hairlineBorder, width: 0.75),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SearchPersonItemAvatar(
                  name: person.name,
                  imagePath: person.profileImagePath,
                ),
                const SizedBox(width: FiraSpacing.sm + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        person.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Flexible(
                            fit: FlexFit.loose,
                            child: Container(
                              key: Key('search_person_role_${person.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colors.accentSoft,
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.tag,
                                ),
                              ),
                              child: Text(
                                roleLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  color: colors.accent,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          if (person.mediaCount > 0) ...[
                            const SizedBox(width: FiraSpacing.xs + 2),
                            Flexible(
                              fit: FlexFit.loose,
                              child: Text(
                                l10n.searchPersonCreditsCount(person.mediaCount),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Horizontal scrollable shelf for multi-person results in Grouped search view.
class SearchPeopleShelf extends StatelessWidget {
  const SearchPeopleShelf({
    super.key,
    required this.people,
    required this.onOpenPerson,
    required this.gutter,
  });

  final List<FiraPersonSearchItem> people;
  final ValueChanged<FiraPersonSearchItem> onOpenPerson;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final shelfHeight = 88.0 + ((textScale - 1.0).clamp(0.0, 1.5) * 36.0);
    return SizedBox(
      key: const Key('search_people_shelf'),
      height: shelfHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: people.length,
        separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.sm + 2),
        itemBuilder: (context, idx) {
          final person = people[idx];
          return RepaintBoundary(
            child: SearchPersonCard(
              person: person,
              width: 244,
              onTap: () => onOpenPerson(person),
            ),
          );
        },
      ),
    );
  }
}

/// Responsive multi-column wrap/grid for the dedicated People search tab.
class SearchPeopleGrid extends StatelessWidget {
  const SearchPeopleGrid({
    super.key,
    required this.people,
    required this.onOpenPerson,
  });

  final List<FiraPersonSearchItem> people;
  final ValueChanged<FiraPersonSearchItem> onOpenPerson;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      key: const Key('search_people_grid'),
      builder: (context, constraints) {
        const spacing = FiraSpacing.sm + 2;
        final width = constraints.maxWidth;
        final columns = width >= 1120
            ? 4
            : width >= 760
            ? 3
            : width >= 440
            ? 2
            : 1;
        final cardWidth = columns <= 1
            ? width
            : (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final person in people)
              RepaintBoundary(
                child: SearchPersonCard(
                  person: person,
                  width: cardWidth,
                  onTap: () => onOpenPerson(person),
                ),
              ),
          ],
        );
      },
    );
  }
}
