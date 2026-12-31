// Apple Infuse 8 / Apple TV+ / FNTV Cinematic Portrait Cast & Crew Shelf:
// Large 72dp circular portrait cards with hairline rim, hover/focus lift,
// centered bold name + muted character/role, and desktop hover scroll paddles.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../home/home_horizontal_shelf.dart';
import 'media_detail_sections.dart';
import 'person_detail_page.dart';

/// Vertical circular portrait Cast & Crew shelf with smooth desktop paddles.
class MediaDetailPortraitCastShelf extends StatelessWidget {
  const MediaDetailPortraitCastShelf({
    super.key,
    required this.credits,
    required this.onPersonTap,
  });

  final List<MediaCreditPerson> credits;
  final ValueChanged<MediaCreditPerson> onPersonTap;

  @override
  Widget build(BuildContext context) {
    if (credits.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);

    return Column(
      key: const Key('media_detail_cast_shelf'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(title: l10n.personTitle, count: credits.length),
        const SizedBox(height: FiraSpacing.md),
        HomeHorizontalShelf(
          height: 148,
          horizontalPadding: 0,
          itemSpacing: FiraSpacing.md,
          bottomPadding: FiraSpacing.xs,
          chevronKeyPrefix: 'detail_cast',
          itemCount: credits.length,
          itemBuilder: (context, idx) => _CastPortraitCard(
            key: Key('cast_portrait_card_$idx'),
            person: credits[idx],
            onTap: () => onPersonTap(credits[idx]),
          ),
        ),
      ],
    );
  }
}

class _CastPortraitCard extends StatefulWidget {
  const _CastPortraitCard({
    super.key,
    required this.person,
    required this.onTap,
  });

  final MediaCreditPerson person;
  final VoidCallback onTap;

  @override
  State<_CastPortraitCard> createState() => _CastPortraitCardState();
}

class _CastPortraitCardState extends State<_CastPortraitCard> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  String _initials(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return (trimmed.length >= 2 ? trimmed.substring(0, 2) : trimmed)
        .toUpperCase();
  }

  String _roleText(AppLocalizations l10n, PersonRole role) => switch (role) {
    PersonRole.actor => l10n.personRoleActor,
    PersonRole.director => l10n.personRoleDirector,
    PersonRole.writer => l10n.personRoleWriter,
    PersonRole.producer => l10n.personRoleProducer,
    PersonRole.crew => l10n.personRoleCrew,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final dur = disableAnim ? Duration.zero : FiraDurations.fast;
    final highlighted = (!isMobile && _hovered) || _focused;
    final scale = disableAnim
        ? 1.0
        : (_pressed ? 0.95 : (highlighted ? 1.04 : 1.0));

    final subtitle = widget.person.character?.trim().isNotEmpty == true
        ? l10n.personAsCharacter(widget.person.character!.trim())
        : _roleText(l10n, widget.person.role);

    final avatar = AnimatedScale(
      scale: scale,
      duration: dur,
      curve: FiraSprings.fastSpatialCurve,
      child: AnimatedContainer(
        duration: dur,
        curve: FiraSprings.fastEffectsCurve,
        width: 74,
        height: 74,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: _focused
                ? colors.accent
                : highlighted
                ? colors.accent.withValues(alpha: 0.65)
                : colors.hairlineBorder,
            width: _focused ? 2.2 : (highlighted ? 1.4 : 0.9),
          ),
          boxShadow: highlighted
              ? [
                  BoxShadow(
                    color: colors.accent.withValues(
                      alpha: _focused ? 0.28 : 0.14,
                    ),
                    blurRadius: 12,
                  ),
                ]
              : const [],
        ),
        child: _PortraitAvatarImage(
          avatarPath: widget.person.avatarPath,
          initials: _initials(widget.person.name),
        ),
      ),
    );

    final card = Focus(
      onFocusChange: (hasFocus) {
        if (_focused != hasFocus) setState(() => _focused = hasFocus);
        if (hasFocus) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || Scrollable.maybeOf(context) == null) return;
            Scrollable.ensureVisible(
              context,
              alignment: 0.5,
              duration: disableAnim ? Duration.zero : FiraDurations.normal,
              curve: Curves.easeOutCubic,
            );
          });
        }
      },
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.space ||
                event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: SizedBox(
          width: 96,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              avatar,
              const SizedBox(height: FiraSpacing.sm),
              Text(
                widget.person.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? card
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() {
                _hovered = false;
                _pressed = false;
              }),
              child: card,
            ),
    );
  }
}

class _PortraitAvatarImage extends StatelessWidget {
  const _PortraitAvatarImage({
    required this.avatarPath,
    required this.initials,
  });

  final String? avatarPath;
  final String initials;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final trimmed = avatarPath?.trim() ?? '';

    Widget fallback() => DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Text(
          initials,
          style: textTheme.titleSmall?.copyWith(
            color: colors.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );

    if (trimmed.isEmpty) return fallback();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          trimmed,
          width: 70,
          height: 70,
          fit: BoxFit.cover,
          cacheWidth: 160,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => fallback(),
        ),
      );
    }
    return ClipOval(
      child: Image.file(
        File(trimmed),
        width: 70,
        height: 70,
        fit: BoxFit.cover,
        cacheWidth: 160,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback(),
      ),
    );
  }
}
