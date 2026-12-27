// Home Screen "My Media / 我的媒体库" 16:9 horizontal shelf with 2×2 poster
// collage cards, custom local cover support, trailing '+' Create Library card,
// desktop context menu / mobile long-press / TV menu, and DPAD TvFocusableCard.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_custom_library_bridge_ext.dart';
import '../../layout/adaptive_layout.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_motion.dart';
import '../library/custom_library_editor_sheet.dart';
import 'home_horizontal_shelf.dart';

/// Builds slivers for the Home "My Media / 我的媒体库" shelf.
List<Widget> buildHomeCustomLibrariesSlivers({
  required BuildContext context,
  required WidgetRef ref,
  required double gutter,
  required String title,
  required List<FiraCustomLibrary> libraries,
  required ValueChanged<FiraCustomLibrary> onOpenLibrary,
  bool showWhenEmpty = false,
}) {
  if (libraries.isEmpty && !showWhenEmpty) return const <Widget>[];
  return <Widget>[
    SliverPadding(
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.lg,
        gutter,
        FiraSpacing.md,
      ),
      sliver: SliverToBoxAdapter(
        child: FiraSectionHeader(
          key: const Key('home_my_media_section_header'),
          title: title,
          count: libraries.length,
        ),
      ),
    ),
    SliverToBoxAdapter(
      child: HomeCustomLibrariesShelf(
        gutter: gutter,
        libraries: libraries,
        onOpenLibrary: onOpenLibrary,
      ),
    ),
  ];
}

/// Horizontal 16:9 shelf rendering custom media library cards + trailing `+` card.
class HomeCustomLibrariesShelf extends ConsumerWidget {
  const HomeCustomLibrariesShelf({
    super.key,
    required this.gutter,
    required this.libraries,
    required this.onOpenLibrary,
  });

  final double gutter;
  final List<FiraCustomLibrary> libraries;
  final ValueChanged<FiraCustomLibrary> onOpenLibrary;

  Future<void> _showLibraryActionsSheet(
    BuildContext context,
    WidgetRef ref,
    FiraCustomLibrary library,
  ) async {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final action = await showFiraAdaptiveSheet<String>(
      context: context,
      title: library.name,
      subtitle: customLibraryContentTypeLabel(locale, library.contentType),
      sideSheetWidth: 360,
      maxDialogWidth: 380,
      builder: (sheetCtx) => Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: Key('custom_library_menu_rescan_${library.id}'),
              leading: const Icon(Icons.sync_rounded),
              title: Text(
                customLibraryLocalized(
                  locale,
                  en: 'Rescan Library',
                  zhHans: '重新扫描此媒体库',
                  zhHant: '重新掃描此媒體庫',
                  ja: 'このライブラリを再スキャン',
                ),
              ),
              onTap: () => Navigator.of(sheetCtx).pop('rescan'),
            ),
            ListTile(
              key: Key('custom_library_menu_edit_${library.id}'),
              leading: const Icon(Icons.edit_outlined),
              title: Text(
                customLibraryLocalized(
                  locale,
                  en: 'Edit Library',
                  zhHans: '编辑媒体库',
                  zhHant: '編輯媒體庫',
                  ja: 'ライブラリを編集',
                ),
              ),
              onTap: () => Navigator.of(sheetCtx).pop('edit'),
            ),
            ListTile(
              key: Key('custom_library_menu_delete_${library.id}'),
              leading: Icon(Icons.delete_outline_rounded, color: colors.danger),
              title: Text(
                customLibraryLocalized(
                  locale,
                  en: 'Delete Library',
                  zhHans: '删除媒体库',
                  zhHant: '刪除媒體庫',
                  ja: 'ライブラリを削除',
                ),
                style: TextStyle(color: colors.danger),
              ),
              onTap: () => Navigator.of(sheetCtx).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    await _dispatchAction(context, ref, library, action);
  }

  Future<void> _showContextMenu(
    BuildContext context,
    WidgetRef ref,
    FiraCustomLibrary library,
    Offset globalPosition,
  ) async {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) {
      await _showLibraryActionsSheet(context, ref, library);
      return;
    }
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        globalPosition & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem<String>(
          key: Key('custom_library_ctx_rescan_${library.id}'),
          value: 'rescan',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.sync_rounded, size: 18),
              const SizedBox(width: FiraSpacing.sm),
              Text(
                customLibraryLocalized(
                  locale,
                  en: 'Rescan Library',
                  zhHans: '重新扫描',
                  zhHant: '重新掃描',
                  ja: '再スキャン',
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          key: Key('custom_library_ctx_edit_${library.id}'),
          value: 'edit',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.edit_outlined, size: 18),
              const SizedBox(width: FiraSpacing.sm),
              Text(
                customLibraryLocalized(
                  locale,
                  en: 'Edit Library',
                  zhHans: '编辑',
                  zhHant: '編輯',
                  ja: '編集',
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          key: Key('custom_library_ctx_delete_${library.id}'),
          value: 'delete',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.delete_outline_rounded, size: 18, color: colors.danger),
              const SizedBox(width: FiraSpacing.sm),
              Text(
                customLibraryLocalized(
                  locale,
                  en: 'Delete Library',
                  zhHans: '删除',
                  zhHant: '刪除',
                  ja: '削除',
                ),
                style: TextStyle(color: colors.danger),
              ),
            ],
          ),
        ),
      ],
    );
    if (!context.mounted || action == null) return;
    await _dispatchAction(context, ref, library, action);
  }

  Future<void> _dispatchAction(
    BuildContext context,
    WidgetRef ref,
    FiraCustomLibrary library,
    String action,
  ) async {
    switch (action) {
      case 'rescan':
        await runCustomLibraryRescan(context, ref, library);
      case 'edit':
        await showCustomLibraryEditorSheet(context, existing: library);
      case 'delete':
        await confirmAndDeleteCustomLibrary(context, ref, library);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adaptive = FiraAdaptiveInfo.of(context);
    final isTv = context.uiProfile.isTv;
    final cardWidth = switch (adaptive.widthClass) {
      WindowWidthClass.compact => 204.0,
      WindowWidthClass.medium => 224.0,
      WindowWidthClass.expanded ||
      WindowWidthClass.large ||
      WindowWidthClass.extraLarge => isTv ? 260.0 : 236.0,
    };
    final cardHeight = cardWidth * 9 / 16;
    final shelfHeight = cardHeight + 34;

    return HomeHorizontalShelf(
      key: const Key('home_custom_libraries_shelf'),
      height: shelfHeight,
      horizontalPadding: gutter,
      chevronKeyPrefix: 'home_my_media',
      itemCount: libraries.length + 1,
      itemBuilder: (context, index) {
        if (index == libraries.length) {
          return SizedBox(
            width: cardWidth,
            height: cardHeight,
            child: _CreateLibraryCard(
              onTap: () => unawaited(showCustomLibraryEditorSheet(context)),
            ),
          );
        }
        final library = libraries[index];
        return SizedBox(
          width: cardWidth,
          height: cardHeight,
          child: _HomeCustomLibraryCard(
            library: library,
            onTap: () => onOpenLibrary(library),
            onSecondaryTapUp: (pos) =>
                unawaited(_showContextMenu(context, ref, library, pos)),
            onLongPress: () =>
                unawaited(_showLibraryActionsSheet(context, ref, library)),
            onMenuPressed: () =>
                unawaited(_showLibraryActionsSheet(context, ref, library)),
          ),
        );
      },
    );
  }
}

class _HomeCustomLibraryCard extends StatelessWidget {
  const _HomeCustomLibraryCard({
    required this.library,
    required this.onTap,
    required this.onSecondaryTapUp,
    required this.onLongPress,
    required this.onMenuPressed,
  });

  final FiraCustomLibrary library;
  final VoidCallback onTap;
  final ValueChanged<Offset> onSecondaryTapUp;
  final VoidCallback onLongPress;
  final VoidCallback onMenuPressed;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final accent =
        parseCustomLibraryHexColor(library.accentColor) ?? colors.accent;

    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.contextMenu ||
                event.logicalKey == LogicalKeyboardKey.info ||
                event.logicalKey == LogicalKeyboardKey.gameButtonY)) {
          onMenuPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TvFocusableCard(
        key: Key('home_custom_library_card_${library.id}'),
        borderRadius: FiraRadius.stillCard,
        semanticLabel: library.name,
        onActivate: onTap,
        child: FiraPressScale(
          pressedScale: 0.97,
          hoverScale: 1.0,
          borderRadius: BorderRadius.circular(FiraRadius.stillCard),
          child: GestureDetector(
            onSecondaryTapUp: (details) =>
                onSecondaryTapUp(details.globalPosition),
            onLongPress: onLongPress,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.stillCard),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  border: Border.all(
                    color: colors.hairlineBorder,
                    width: 0.75,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _CustomLibraryCoverArtwork(
                      library: library,
                      accent: accent,
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.45, 1.0],
                          colors: [
                            FiraPalette.oledBackground.withValues(alpha: 0.16),
                            FiraPalette.oledBackground.withValues(alpha: 0.28),
                            FiraPalette.oledBackground.withValues(alpha: 0.86),
                          ],
                        ),
                      ),
                    ),
                    // Top-left icon badge
                    Positioned(
                      top: FiraSpacing.sm,
                      left: FiraSpacing.sm,
                      child: FiraGlassSurface(
                        tier: FiraGlassTier.pill,
                        enableDesktopBlur: false,
                        tintColor: FiraPalette.oledBackground,
                        opacity: 0.76,
                        borderRadius: BorderRadius.circular(FiraRadius.tag),
                        padding: const EdgeInsets.all(FiraSpacing.xs + 1),
                        child: Icon(
                          resolveCustomLibraryIcon(library.icon),
                          size: 15,
                          color: accent,
                        ),
                      ),
                    ),
                    // Top-right item count + menu trigger
                    Positioned(
                      top: FiraSpacing.sm,
                      right: FiraSpacing.sm,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FiraGlassSurface(
                            tier: FiraGlassTier.pill,
                            enableDesktopBlur: false,
                            tintColor: FiraPalette.oledBackground,
                            opacity: 0.78,
                            borderRadius: BorderRadius.circular(FiraRadius.pill),
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.sm,
                              vertical: 3,
                            ),
                            child: Text(
                              '${library.itemCount}',
                              key: Key(
                                'home_custom_library_count_${library.id}',
                              ),
                              style: const TextStyle(
                                color: FiraPalette.cinemaWhiteButton,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                height: 1.15,
                              ),
                            ),
                          ),
                          const SizedBox(width: FiraSpacing.xs),
                          Material(
                            color: FiraPalette.oledBackground.withValues(
                              alpha: 0.62,
                            ),
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: Key(
                                'home_custom_library_more_${library.id}',
                              ),
                              onTap: onMenuPressed,
                              child: const SizedBox(
                                width: 24,
                                height: 24,
                                child: Icon(
                                  Icons.more_horiz_rounded,
                                  size: 15,
                                  color: FiraPalette.cinemaWhiteButton,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Bottom library title + subtitle
                    Positioned(
                      left: FiraSpacing.md,
                      right: FiraSpacing.md,
                      bottom: FiraSpacing.sm + 2,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            library.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              color: FiraPalette.cinemaWhiteButton,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            customLibraryContentTypeLabel(
                              locale,
                              library.contentType,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall?.copyWith(
                              color: FiraPalette.cinemaWhiteButton.withValues(
                                alpha: 0.78,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CreateLibraryCard extends StatelessWidget {
  const _CreateLibraryCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return TvFocusableCard(
      key: const Key('home_custom_library_create_card'),
      borderRadius: FiraRadius.stillCard,
      onActivate: onTap,
      child: FiraPressScale(
        pressedScale: 0.97,
        hoverScale: 1.0,
        borderRadius: BorderRadius.circular(FiraRadius.stillCard),
        child: Container(
          decoration: BoxDecoration(
            color: colors.surfaceVariant.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(FiraRadius.stillCard),
            border: Border.all(
              color: colors.hairlineBorder,
              width: 1.25,
            ),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: colors.accentSoft,
                  child: Icon(
                    Icons.add_rounded,
                    color: colors.accent,
                    size: 22,
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  customLibraryLocalized(
                    locale,
                    en: 'New Library',
                    zhHans: '新建媒体库',
                    zhHant: '建立媒體庫',
                    ja: '新しいライブラリ',
                  ),
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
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

class _CustomLibraryCoverArtwork extends StatelessWidget {
  const _CustomLibraryCoverArtwork({
    required this.library,
    required this.accent,
  });

  final FiraCustomLibrary library;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final customPath = library.customCoverPath?.trim() ?? '';
    if (library.coverMode == 'custom' && customPath.isNotEmpty) {
      return _ArtworkTile(
        key: Key('custom_library_custom_cover_${library.id}'),
        path: customPath,
        fallback: _GradientFallback(library: library, accent: accent),
      );
    }

    final posters = library.previewPosters.take(4).toList(growable: false);
    if (posters.isEmpty) {
      return _GradientFallback(library: library, accent: accent);
    }
    if (posters.length == 1) {
      return _ArtworkTile(
        path: posters[0],
        fallback: _GradientFallback(library: library, accent: accent),
      );
    }
    if (posters.length == 2) {
      return Row(
        key: Key('custom_library_collage_${library.id}'),
        children: [
          Expanded(
            child: _ArtworkTile(
              path: posters[0],
              fallback: _GradientFallback(library: library, accent: accent),
            ),
          ),
          const SizedBox(width: 1.5),
          Expanded(
            child: _ArtworkTile(
              path: posters[1],
              fallback: _GradientFallback(library: library, accent: accent),
            ),
          ),
        ],
      );
    }

    // 3 or 4 posters -> 2×2 mosaic grid
    final cells = [
      posters[0],
      posters[1],
      posters[2],
      posters.length >= 4 ? posters[3] : posters[0],
    ];
    return Column(
      key: Key('custom_library_collage_${library.id}'),
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _ArtworkTile(
                  path: cells[0],
                  fallback: _GradientFallback(library: library, accent: accent),
                ),
              ),
              const SizedBox(width: 1.5),
              Expanded(
                child: _ArtworkTile(
                  path: cells[1],
                  fallback: _GradientFallback(library: library, accent: accent),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 1.5),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _ArtworkTile(
                  path: cells[2],
                  fallback: _GradientFallback(library: library, accent: accent),
                ),
              ),
              const SizedBox(width: 1.5),
              Expanded(
                child: _ArtworkTile(
                  path: cells[3],
                  fallback: _GradientFallback(library: library, accent: accent),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ArtworkTile extends StatelessWidget {
  const _ArtworkTile({
    super.key,
    required this.path,
    required this.fallback,
  });

  final String path;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final trimmed = path.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        cacheWidth: 360,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    if (trimmed.isNotEmpty) {
      return Image.file(
        File(trimmed),
        fit: BoxFit.cover,
        cacheWidth: 360,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return fallback;
  }
}

class _GradientFallback extends StatelessWidget {
  const _GradientFallback({required this.library, required this.accent});

  final FiraCustomLibrary library;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.34),
            colors.surfaceElevated,
            colors.surfaceVariant,
          ],
        ),
      ),
      child: Center(
        child: Icon(
          resolveCustomLibraryIcon(library.icon),
          size: 38,
          color: accent.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}
