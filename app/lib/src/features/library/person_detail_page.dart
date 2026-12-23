// 演职员详情页（LIB-08）：展示演职员头像、姓名/原名、职别徽章、简介及本地片库关联电影与剧集。
//
// 严格遵循架构约束：全部颜色、圆角、间距与动效均来自 tokens.dart，零硬编码十六进制色值。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/tv_focus.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';

/// 演职员职别枚举。
enum PersonRole { actor, director, writer, producer, crew }

/// 演职员在用户本地片库中的单条参演/主创作品记录。
@immutable
class PersonCreditEntry {
  const PersonCreditEntry({
    required this.itemId,
    required this.uid,
    required this.kind,
    required this.title,
    this.originalTitle,
    this.year,
    this.rating,
    this.posterPath,
    this.backdropPath,
    this.character,
    this.role = PersonRole.actor,
    this.resolutionBadge,
    this.hdrBadge,
    this.videoCodec,
    this.isWatched = false,
    this.progressFraction = 0.0,
    this.childCount = 0,
  });

  /// 从 [FiraMediaItem] 直接映射为 [PersonCreditEntry]，便于详情页与服务层一步接入。
  factory PersonCreditEntry.fromMediaItem(
    FiraMediaItem item, {
    PersonRole role = PersonRole.actor,
    String? character,
  }) {
    final progress = item.durationMs > 0
        ? (item.positionMs / item.durationMs).clamp(0.0, 1.0)
        : 0.0;
    return PersonCreditEntry(
      itemId: item.id,
      uid: item.uid,
      kind: item.kind,
      title: item.title,
      originalTitle: item.originalTitle,
      year: item.year,
      rating: item.rating,
      posterPath: item.posterPath,
      backdropPath: item.backdropPath,
      character: character,
      role: role,
      resolutionBadge: item.resolutionBadge,
      hdrBadge: item.hdrBadge,
      videoCodec: item.videoCodec,
      isWatched: item.isWatched,
      progressFraction: progress,
      childCount: item.childCount,
    );
  }

  final int itemId;
  final String uid;
  final String kind;
  final String title;
  final String? originalTitle;
  final int? year;
  final double? rating;
  final String? posterPath;
  final String? backdropPath;
  final String? character;
  final PersonRole role;
  final String? resolutionBadge;
  final String? hdrBadge;
  final String? videoCodec;
  final bool isWatched;
  final double progressFraction;
  final int childCount;

  bool get isMovie => kind.toLowerCase() == 'movie';
  bool get isSeries => !isMovie;
}

/// 演职员详情页完整数据模型（与后端/FFI 解耦）。
@immutable
class PersonDetailData {
  const PersonDetailData({
    required this.name,
    this.originalName,
    this.avatarPath,
    this.roles = const [],
    this.biography,
    this.credits = const [],
  });

  final String name;
  final String? originalName;
  final String? avatarPath;
  final List<PersonRole> roles;
  final String? biography;
  final List<PersonCreditEntry> credits;

  /// 若未显式传入职别列表，则自动从关联作品去重推导。
  List<PersonRole> get effectiveRoles {
    if (roles.isNotEmpty) return roles;
    final seen = <PersonRole>{};
    return [for (final c in credits) if (seen.add(c.role)) c.role];
  }

  List<PersonCreditEntry> get movieCredits =>
      credits.where((e) => e.isMovie).toList(growable: false);

  List<PersonCreditEntry> get seriesCredits =>
      credits.where((e) => e.isSeries).toList(growable: false);

  List<PersonCreditEntry> get sortedCredits {
    final copy = List<PersonCreditEntry>.of(credits);
    copy.sort((a, b) {
      final yearCmp = (b.year ?? 0).compareTo(a.year ?? 0);
      return yearCmp != 0 ? yearCmp : a.title.compareTo(b.title);
    });
    return copy;
  }
}

enum _CreditFilter { all, movies, series }

/// 影院级演职员详情页（LIB-08）。
class PersonDetailPage extends StatefulWidget {
  const PersonDetailPage({
    super.key,
    required this.person,
    this.onCreditTap,
    this.enableTvFocus = false,
  });

  final PersonDetailData person;
  final ValueChanged<PersonCreditEntry>? onCreditTap;
  final bool enableTvFocus;

  @override
  State<PersonDetailPage> createState() => _PersonDetailPageState();
}

class _PersonDetailPageState extends State<PersonDetailPage> {
  _CreditFilter _filter = _CreditFilter.all;
  bool _bioExpanded = false;

  List<PersonCreditEntry> get _filteredCredits {
    final sorted = widget.person.sortedCredits;
    return switch (_filter) {
      _CreditFilter.all => sorted,
      _CreditFilter.movies =>
        sorted.where((e) => e.isMovie).toList(growable: false),
      _CreditFilter.series =>
        sorted.where((e) => e.isSeries).toList(growable: false),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final profile = context.uiProfile;
    final isWide = context.widthClass >= WindowWidthClass.medium;
    final gutter = profile.isTv
        ? profile.horizontalGutter
        : (context.widthClass >= WindowWidthClass.expanded
              ? FiraSpacing.pageGutterDesktop
              : FiraSpacing.pageGutter);
    final filtered = _filteredCredits;
    final movieCount = widget.person.movieCredits.length;
    final seriesCount = widget.person.seriesCredits.length;
    final useTvCard = widget.enableTvFocus || profile.isTv;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: _PersonHeroHeader(
              person: widget.person,
              isWide: isWide,
              gutter: gutter,
              bioExpanded: _bioExpanded,
              onToggleBio: () => setState(() => _bioExpanded = !_bioExpanded),
            ),
          ),
          if (widget.person.credits.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xl,
                  gutter,
                  FiraSpacing.md,
                ),
                child: Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Text(
                      l10n.personFilmography,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Wrap(
                      spacing: FiraSpacing.sm,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        _FilterChipButton(
                          label:
                              '${l10n.personFilterAll} (${widget.person.credits.length})',
                          selected: _filter == _CreditFilter.all,
                          onTap: () =>
                              setState(() => _filter = _CreditFilter.all),
                        ),
                        if (movieCount > 0)
                          _FilterChipButton(
                            label: '${l10n.personFilterMovies} ($movieCount)',
                            selected: _filter == _CreditFilter.movies,
                            onTap: () =>
                                setState(() => _filter = _CreditFilter.movies),
                          ),
                        if (seriesCount > 0)
                          _FilterChipButton(
                            label: '${l10n.personFilterSeries} ($seriesCount)',
                            selected: _filter == _CreditFilter.series,
                            onTap: () =>
                                setState(() => _filter = _CreditFilter.series),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: FiraEmptyState(
                pose: FiraMascotPose.thinking,
                title: l10n.personEmptyCredits,
                mascotSize: 132,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.sm,
                gutter,
                FiraSpacing.xxxl,
              ),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final entry = filtered[index];
                  return _PersonCreditCard(
                    entry: entry,
                    useTvFocus: useTvCard,
                    onTap: () => widget.onCreditTap?.call(entry),
                  );
                }, childCount: filtered.length),
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: profile.isTv ? 220 : 188,
                  mainAxisSpacing: FiraSpacing.lg,
                  crossAxisSpacing: FiraSpacing.md,
                  childAspectRatio: 0.54,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PersonHeroHeader extends StatelessWidget {
  const _PersonHeroHeader({
    required this.person,
    required this.isWide,
    required this.gutter,
    required this.bioExpanded,
    required this.onToggleBio,
  });

  final PersonDetailData person;
  final bool isWide;
  final double gutter;
  final bool bioExpanded;
  final VoidCallback onToggleBio;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final theme = Theme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final orig = person.originalName?.trim() ?? '';
    final hasOriginal = orig.isNotEmpty && orig != person.name.trim();
    final bio = person.biography?.trim() ?? '';

    final metaColumn = Column(
      crossAxisAlignment: isWide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          person.name,
          textAlign: isWide ? TextAlign.start : TextAlign.center,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        if (hasOriginal) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            orig,
            textAlign: isWide ? TextAlign.start : TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        const SizedBox(height: FiraSpacing.md),
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs,
          alignment: isWide ? WrapAlignment.start : WrapAlignment.center,
          children: [
            for (final role in person.effectiveRoles)
              TechBadge(label: _roleLabel(l10n, role), tone: _roleTone(role)),
            TechBadge(
              label: l10n.personKnownForCount(person.credits.length),
              tone: TechBadgeTone.neutral,
            ),
          ],
        ),
        if (bio.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.lg),
          GestureDetector(
            onTap: onToggleBio,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(FiraSpacing.md),
              decoration: BoxDecoration(
                color: colors.surfaceElevated.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(FiraRadius.md),
                border: Border.all(
                  color: colors.outline.withValues(alpha: 0.7),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.personBiography,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.flameGold,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.xs),
                  Text(
                    bio,
                    maxLines: bioExpanded ? null : 4,
                    overflow: bioExpanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colors.accentSoft.withValues(alpha: 0.55),
            theme.scaffoldBackgroundColor,
          ],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          gutter,
          topPad + FiraSpacing.md,
          gutter,
          FiraSpacing.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (Navigator.of(context).canPop())
                  IconButton(
                    tooltip: l10n.playerBack,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                Text(
                  l10n.personTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.lg),
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PersonPortrait(
                    name: person.name,
                    avatarPath: person.avatarPath,
                    size: 128,
                  ),
                  const SizedBox(width: FiraSpacing.xl),
                  Expanded(child: metaColumn),
                ],
              )
            else
              Column(
                children: [
                  _PersonPortrait(
                    name: person.name,
                    avatarPath: person.avatarPath,
                    size: 112,
                  ),
                  const SizedBox(height: FiraSpacing.lg),
                  metaColumn,
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _PersonPortrait extends StatelessWidget {
  const _PersonPortrait({
    required this.name,
    required this.avatarPath,
    required this.size,
  });

  final String name;
  final String? avatarPath;
  final double size;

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

  Widget _placeholder(BuildContext context) {
    final colors = context.firaColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.accentSoft, colors.surfaceVariant],
        ),
      ),
      child: Center(
        child: Text(
          _initials(name),
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            color: colors.flameGold,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: colors.accent.withValues(alpha: 0.65),
          width: 2.5,
        ),
        boxShadow: [
          BoxShadow(color: colors.accent.withValues(alpha: 0.22), blurRadius: 20),
        ],
      ),
      child: ClipOval(
        child: _buildArtworkImage(avatarPath, fallback: _placeholder(context)),
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: AnimatedContainer(
        duration: FiraDurations.fast,
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.md,
          vertical: FiraSpacing.xs + 2,
        ),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surfaceVariant,
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          border: Border.all(color: selected ? colors.accent : colors.outline),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: selected ? colors.accent : colors.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _PersonCreditCard extends StatelessWidget {
  const _PersonCreditCard({
    required this.entry,
    required this.useTvFocus,
    required this.onTap,
  });

  final PersonCreditEntry entry;
  final bool useTvFocus;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final roleCaption =
        (entry.character != null && entry.character!.trim().isNotEmpty)
        ? l10n.personAsCharacter(entry.character!.trim())
        : _roleLabel(l10n, entry.role);
    final metaParts = <String>[
      if (entry.year != null) '${entry.year}',
      if (entry.isSeries && entry.childCount > 0)
        '${entry.childCount} EP'
      else if (entry.videoCodec != null && entry.videoCodec!.isNotEmpty)
        entry.videoCodec!.toUpperCase(),
    ];
    final posterFallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.surfaceVariant, colors.accentSoft],
        ),
      ),
      child: Center(
        child: Icon(
          entry.isSeries ? Icons.tv_rounded : Icons.movie_creation_rounded,
          size: 36,
          color: colors.onSurfaceVariant.withValues(alpha: 0.7),
        ),
      ),
    );
    final cardBody = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _buildArtworkImage(entry.posterPath, fallback: posterFallback),
                Positioned(
                  top: FiraSpacing.sm, left: FiraSpacing.sm, right: FiraSpacing.sm,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: FiraSpacing.xs, runSpacing: FiraSpacing.xs,
                          children: [
                            if (entry.resolutionBadge != null)
                              TechBadge(label: entry.resolutionBadge!, tone: TechBadgeTone.cyan),
                            if (entry.hdrBadge != null)
                              TechBadge(label: entry.hdrBadge!, tone: TechBadgeTone.gold),
                          ],
                        ),
                      ),
                      if (entry.isWatched)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.xs + 2, vertical: FiraSpacing.xxs,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surfaceElevated.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(FiraRadius.pill),
                            border: Border.all(color: colors.cinemaCyan.withValues(alpha: 0.6)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_circle_rounded, size: 12, color: colors.cinemaCyan),
                              const SizedBox(width: 3),
                              Text(
                                l10n.personWatchedBadge,
                                style: textTheme.labelSmall?.copyWith(
                                  color: colors.cinemaCyan, fontWeight: FontWeight.w700, fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                if (entry.rating != null && entry.rating! > 0)
                  Positioned(
                    right: FiraSpacing.sm,
                    bottom: entry.progressFraction > 0 && !entry.isWatched
                        ? FiraSpacing.sm + 4
                        : FiraSpacing.sm,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.xs + 2, vertical: FiraSpacing.xxs,
                      ),
                      decoration: BoxDecoration(
                        color: colors.scrim,
                        borderRadius: BorderRadius.circular(FiraRadius.xs),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.star_rounded, size: 13, color: colors.flameGold),
                          const SizedBox(width: 2),
                          Text(
                            entry.rating!.toStringAsFixed(1),
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.flameGold, fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (entry.progressFraction > 0 && !entry.isWatched)
                  Positioned(
                    left: 0, right: 0, bottom: 0,
                    child: LinearProgressIndicator(
                      value: entry.progressFraction.clamp(0.0, 1.0),
                      minHeight: 3.5,
                      backgroundColor: colors.scrim,
                      valueColor: AlwaysStoppedAnimation(colors.accent),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: FiraSpacing.sm),
        Text(
          entry.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: FiraSpacing.xxs),
        Text(
          metaParts.isEmpty ? entry.kind.toUpperCase() : metaParts.join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: FiraSpacing.xxs),
        Text(
          roleCaption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelSmall?.copyWith(
            color: colors.flameGold,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );

    if (useTvFocus) {
      return RepaintBoundary(
        child: TvFocusableCard(
          onActivate: onTap,
          useGoldRing: true,
          semanticLabel: entry.title,
          child: cardBody,
        ),
      );
    }
    return RepaintBoundary(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
        child: cardBody,
      ),
    );
  }
}

Widget _buildArtworkImage(String? rawPath, {required Widget fallback}) {
  final path = rawPath?.trim() ?? '';
  if (path.startsWith('http://') || path.startsWith('https://')) {
    return Image.network(
      path,
      fit: BoxFit.cover,
      cacheWidth: 400,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stack) => fallback,
    );
  }
  if (path.isNotEmpty) {
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: 400,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stack) => fallback,
    );
  }
  return fallback;
}

String _roleLabel(AppLocalizations l10n, PersonRole role) => switch (role) {
  PersonRole.actor => l10n.personRoleActor,
  PersonRole.director => l10n.personRoleDirector,
  PersonRole.writer => l10n.personRoleWriter,
  PersonRole.producer => l10n.personRoleProducer,
  PersonRole.crew => l10n.personRoleCrew,
};

TechBadgeTone _roleTone(PersonRole role) => switch (role) {
  PersonRole.director => TechBadgeTone.flame,
  PersonRole.actor => TechBadgeTone.gold,
  PersonRole.writer => TechBadgeTone.cyan,
  PersonRole.producer || PersonRole.crew => TechBadgeTone.neutral,
};
