// Extracted TV 6×6 DPAD keyboard, federated Direct Mode remote server slivers,
// and auxiliary search widgets for `SearchPage`.

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../sources/direct_server_browser_widgets.dart';

/// 36 keys laid out as an embedded 6×6 DPAD A–Z / 0–9 TV keyboard.
const List<String> kTvSearchKeyboardKeys = <String>[
  'A', 'B', 'C', 'D', 'E', 'F',
  'G', 'H', 'I', 'J', 'K', 'L',
  'M', 'N', 'O', 'P', 'Q', 'R',
  'S', 'T', 'U', 'V', 'W', 'X',
  'Y', 'Z', '0', '1', '2', '3',
  '4', '5', '6', '7', '8', '9',
];

/// Federated search result bucket for one Zero-Index Direct Mode remote server.
@immutable
class SearchRemoteServerGroup {
  const SearchRemoteServerGroup({
    required this.source,
    this.items = const [],
    this.totalCount = 0,
    this.error,
  });

  final FiraSource source;
  final List<FiraDirectMediaItem> items;
  final int totalCount;
  final String? error;
}

/// 4-locale switch helper shared by `SearchPage` and its TV/remote widgets.
String searchLocalizedText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => switch (locale.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};

/// Builds slivers for the federated "Remote Servers" search section.
List<Widget> buildSearchRemoteSectionSlivers(
  BuildContext context, {
  required Locale locale,
  required double gutter,
  required double maxCrossAxisExtent,
  required bool searchingRemote,
  required int remoteHitCount,
  required List<SearchRemoteServerGroup> remoteGroups,
  required void Function(FiraSource source, FiraDirectMediaItem item)
  onOpenRemoteItem,
  required ValueChanged<FiraSource> onOpenRemoteServer,
}) {
  final colors = context.firaColors;
  final textTheme = Theme.of(context).textTheme;
  final remoteTitle = searchLocalizedText(
    locale,
    en: 'Remote Servers',
    zhHans: '远程服务器',
    zhHant: '遠端伺服器',
    ja: 'リモートサーバー',
  );
  final slivers = <Widget>[
    SliverPadding(
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.sm,
        gutter,
        FiraSpacing.sm,
      ),
      sliver: SliverToBoxAdapter(
        child: FiraSectionHeader(
          key: const Key('search_section_remote'),
          title: remoteTitle,
          count: remoteHitCount > 0 ? remoteHitCount : null,
        ),
      ),
    ),
  ];

  if (searchingRemote) {
    slivers.add(
      SliverPadding(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
        sliver: SliverToBoxAdapter(
          child: Row(
            key: const Key('search_remote_loading'),
            children: [
              SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.accent,
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Text(
                searchLocalizedText(
                  locale,
                  en: 'Searching remote servers…',
                  zhHans: '正在检索远程直连服务器…',
                  zhHant: '正在搜尋遠端直連伺服器…',
                  ja: 'リモートサーバーを検索中…',
                ),
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return slivers;
  }

  for (final group in remoteGroups) {
    if (group.items.isEmpty && group.error == null) continue;
    slivers.add(
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          gutter,
          FiraSpacing.xs,
          gutter,
          FiraSpacing.xs,
        ),
        sliver: SliverToBoxAdapter(
          child: Row(
            key: Key('search_remote_server_header_${group.source.id}'),
            children: [
              Icon(
                Icons.dns_outlined,
                size: 16,
                color: group.error != null
                    ? colors.warning
                    : colors.onSurfaceVariant,
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
              Expanded(
                child: Text(
                  group.error != null
                      ? '${group.source.name} · ${searchLocalizedText(locale, en: 'Unavailable', zhHans: '暂时不可用', zhHant: '暫時無法連線', ja: '接続できません')}'
                      : '${group.source.name} (${group.totalCount})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelLarge?.copyWith(
                    color: group.error != null
                        ? colors.warning
                        : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (group.error == null && group.items.isNotEmpty)
                TextButton(
                  key: Key('search_remote_browse_${group.source.id}'),
                  onPressed: () => onOpenRemoteServer(group.source),
                  child: Text(
                    searchLocalizedText(
                      locale,
                      en: 'Browse',
                      zhHans: '浏览服务器',
                      zhHant: '瀏覽伺服器',
                      ja: 'サーバーを開く',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (group.items.isNotEmpty) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: maxCrossAxisExtent,
              childAspectRatio: 0.58,
              mainAxisSpacing: FiraSpacing.lg,
              crossAxisSpacing: FiraSpacing.md,
            ),
            delegate: SliverChildBuilderDelegate((context, idx) {
              final item = group.items[idx];
              return DirectPosterCard(
                item: item,
                onTap: () => onOpenRemoteItem(group.source, item),
              );
            }, childCount: group.items.length),
          ),
        ),
      );
    }
  }

  return slivers;
}

/// Embedded TV 6×6 DPAD A–Z / 0–9 keyboard for instant Pinyin-initial search.
class TvDpadSearchKeyboard extends StatelessWidget {
  const TvDpadSearchKeyboard({
    super.key,
    required this.locale,
    required this.onKeyTap,
    required this.onBackspace,
    required this.onSpace,
    required this.onClear,
    required this.onSwitchToSystemIme,
  });

  final Locale locale;
  final ValueChanged<String> onKeyTap;
  final VoidCallback onBackspace;
  final VoidCallback onSpace;
  final VoidCallback onClear;
  final VoidCallback onSwitchToSystemIme;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    Widget actionButton({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback onActivate,
    }) => Expanded(
      child: TvFocusableCard(
        key: key,
        onActivate: onActivate,
        borderRadius: FiraRadius.control,
        focusedScale: 1.04,
        semanticLabel: label,
        child: Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.surfaceVariant,
            borderRadius: BorderRadius.circular(FiraRadius.control),
            border: Border.all(color: colors.hairlineBorder, width: 0.75),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: colors.onSurfaceVariant),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Container(
      key: const Key('tv_dpad_keyboard'),
      width: 328,
      color: Theme.of(context).colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.lg,
        FiraSpacing.xl,
        FiraSpacing.md,
        FiraSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.keyboard_alt_outlined, size: 16, color: colors.accent),
                const SizedBox(width: FiraSpacing.xs),
                Expanded(
                  child: Text(
                    searchLocalizedText(
                      locale,
                      en: 'Initials or keyword',
                      zhHans: '拼音首字母 / 关键字',
                      zhHant: '拼音首字母 / 關鍵字',
                      ja: '頭文字 / キーワード',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
            Row(
              children: [
                actionButton(
                  key: const Key('tv_keyboard_backspace'),
                  icon: Icons.backspace_outlined,
                  label: searchLocalizedText(
                    locale,
                    en: 'Del',
                    zhHans: '退格',
                    zhHant: '退格',
                    ja: '削除',
                  ),
                  onActivate: onBackspace,
                ),
                const SizedBox(width: FiraSpacing.xs),
                actionButton(
                  key: const Key('tv_keyboard_space'),
                  icon: Icons.space_bar_rounded,
                  label: searchLocalizedText(
                    locale,
                    en: 'Space',
                    zhHans: '空格',
                    zhHant: '空白',
                    ja: '空白',
                  ),
                  onActivate: onSpace,
                ),
                const SizedBox(width: FiraSpacing.xs),
                actionButton(
                  key: const Key('tv_keyboard_clear'),
                  icon: Icons.clear_all_rounded,
                  label: searchLocalizedText(
                    locale,
                    en: 'Clear',
                    zhHans: '清空',
                    zhHant: '清除',
                    ja: '消去',
                  ),
                  onActivate: onClear,
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),
            GridView.builder(
              key: const Key('tv_keyboard_grid'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: kTvSearchKeyboardKeys.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 6,
                crossAxisSpacing: FiraSpacing.xs,
                mainAxisSpacing: FiraSpacing.xs,
                childAspectRatio: 1.0,
              ),
              itemBuilder: (context, idx) {
                final ch = kTvSearchKeyboardKeys[idx];
                return TvFocusableCard(
                  key: Key('tv_key_$ch'),
                  autofocus: idx == 0,
                  onActivate: () => onKeyTap(ch),
                  borderRadius: FiraRadius.control,
                  focusedScale: 1.08,
                  semanticLabel: ch,
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.surfaceElevated,
                      borderRadius: BorderRadius.circular(FiraRadius.control),
                      border: Border.all(
                        color: colors.hairlineBorder,
                        width: 0.75,
                      ),
                    ),
                    child: Text(
                      ch,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: FiraSpacing.md),
            TvFocusableCard(
              key: const Key('tv_keyboard_ime_toggle'),
              onActivate: onSwitchToSystemIme,
              borderRadius: FiraRadius.control,
              focusedScale: 1.03,
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md),
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(
                    color: colors.hairlineBorder,
                    width: 0.75,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.keyboard_rounded,
                      size: 17,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: FiraSpacing.xs + 2),
                    Text(
                      searchLocalizedText(
                        locale,
                        en: 'System Keyboard',
                        zhHans: '切换系统输入法',
                        zhHant: '切換系統輸入法',
                        ja: 'システムキーボード',
                      ),
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SearchPersonAvatar extends StatelessWidget {
  const SearchPersonAvatar({super.key, required this.person});

  final FiraPersonDetail person;

  String _initials(String name) {
    final t = name.trim();
    if (t.isEmpty) return '?';
    final parts = t.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return (t.length >= 2 ? t.substring(0, 2) : t).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final path = person.profileImagePath?.trim() ?? '';
    Widget fallback() => CircleAvatar(
      radius: 16,
      backgroundColor: colors.surfaceVariant,
      child: Text(
        _initials(person.name),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    if (path.isEmpty) return fallback();
    final isNet = path.startsWith('http://') || path.startsWith('https://');
    return ClipOval(
      child: isNet
          ? Image.network(
              path,
              width: 32,
              height: 32,
              fit: BoxFit.cover,
              cacheWidth: 96,
              errorBuilder: (_, _, _) => fallback(),
            )
          : Image.file(
              File(path),
              width: 32,
              height: 32,
              fit: BoxFit.cover,
              cacheWidth: 96,
              errorBuilder: (_, _, _) => fallback(),
            ),
    );
  }
}

class SearchFilterChip extends StatelessWidget {
  const SearchFilterChip({
    super.key,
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
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);
    return FiraPressScale(
      onTap: onTap,
      pressedScale: 0.95,
      hoverScale: 1.03,
      borderRadius: BorderRadius.circular(FiraRadius.control),
      child: AnimatedContainer(
        duration: dur,
        curve: FiraCurves.expressive,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surfaceVariant,
          borderRadius: BorderRadius.circular(FiraRadius.control),
          border: Border.all(
            color: selected
                ? colors.accent.withValues(alpha: 0.6)
                : colors.hairlineBorder,
            width: selected ? 1.0 : 0.75,
          ),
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

/// Empty-query state with recent search chips and 1-tap clear.
class SearchEmptyWithRecents extends StatelessWidget {
  const SearchEmptyWithRecents({
    super.key,
    required this.recentQueries,
    required this.gutter,
    required this.bottomClearance,
    required this.onApplyQuery,
    required this.onRemoveQuery,
    required this.onClearAll,
  });

  final List<String> recentQueries;
  final double gutter;
  final double bottomClearance;
  final ValueChanged<String> onApplyQuery;
  final ValueChanged<String> onRemoveQuery;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (recentQueries.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(bottom: bottomClearance),
        child: FiraEmptyState(
          key: const ValueKey('search_empty_prompt'),
          pose: FiraMascotPose.thinking,
          title: l10n.navSearch,
          body: l10n.searchEmptyPrompt,
        ),
      );
    }
    return SingleChildScrollView(
      key: const ValueKey('search_recent_container'),
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.md,
        gutter,
        bottomClearance,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FiraSectionHeader(
            title: l10n.searchRecentTitle,
            trailing: TextButton.icon(
              key: const Key('search_clear_recent_btn'),
              onPressed: onClearAll,
              icon: const Icon(Icons.delete_sweep_outlined, size: 17),
              label: Text(l10n.commonClear),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (var i = 0; i < recentQueries.length; i++)
                InputChip(
                  key: Key('search_recent_chip_$i'),
                  avatar: const Icon(Icons.history_rounded, size: 16),
                  label: Text(recentQueries[i]),
                  onPressed: () => onApplyQuery(recentQueries[i]),
                  onDeleted: () => onRemoveQuery(recentQueries[i]),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xl),
          FiraEmptyState(
            pose: FiraMascotPose.thinking,
            title: l10n.navSearch,
            body: l10n.searchEmptyPrompt,
          ),
        ],
      ),
    );
  }
}

/// People search result pill wrap.
class SearchPeopleWrap extends StatelessWidget {
  const SearchPeopleWrap({
    super.key,
    required this.people,
    required this.onOpenPerson,
  });

  final List<FiraPersonDetail> people;
  final ValueChanged<FiraPersonDetail> onOpenPerson;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Wrap(
      spacing: FiraSpacing.sm,
      runSpacing: FiraSpacing.sm,
      children: [
        for (final person in people)
          InkWell(
            key: Key('search_person_${person.id}'),
            onTap: () => onOpenPerson(person),
            borderRadius: BorderRadius.circular(FiraRadius.pill),
            child: Container(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.xs + 2,
                FiraSpacing.xs + 2,
                FiraSpacing.md,
                FiraSpacing.xs + 2,
              ),
              decoration: BoxDecoration(
                color: colors.surfaceElevated,
                borderRadius: BorderRadius.circular(FiraRadius.pill),
                border: Border.all(color: colors.hairlineBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SearchPersonAvatar(person: person),
                  const SizedBox(width: FiraSpacing.sm),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        person.name,
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (person.credits.isNotEmpty)
                        Text(
                          l10n.searchPersonCreditsCount(person.credits.length),
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Floating Liquid Glass search bar with TV System-IME return toggle & clear button.
class SearchGlassInputBar extends StatelessWidget {
  const SearchGlassInputBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.focused,
    required this.constrainWidth,
    required this.maxWidth,
    required this.gutter,
    required this.isTv,
    required this.useSystemIme,
    required this.onQueryChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.onSwitchToDpadKeyboard,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool focused;
  final bool constrainWidth;
  final double maxWidth;
  final double gutter;
  final bool isTv;
  final bool useSystemIme;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final VoidCallback onSwitchToDpadKeyboard;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final locale = Localizations.localeOf(context);
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);
    final showTvDpadKeyboard = isTv && !useSystemIme;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.xl,
        gutter,
        FiraSpacing.sm,
      ),
      child: Center(
        child: ConstrainedBox(
          key: const Key('search_bar_constraint'),
          constraints: BoxConstraints(
            maxWidth: constrainWidth ? maxWidth : double.infinity,
          ),
          child: FiraGlassSurface(
            key: const Key('search_glass_bar'),
            tier: FiraGlassTier.pill,
            enableDesktopBlur: true,
            showShadow: true,
            tintColor: focused
                ? Color.alphaBlend(
                    colors.accent.withValues(alpha: isDark ? 0.14 : 0.08),
                    colors.surfaceElevated,
                  )
                : null,
            rimWidth: focused ? 1.25 : 0.75,
            borderRadius: BorderRadius.circular(FiraRadius.pill),
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.xs,
              vertical: 2,
            ),
            child: TextField(
              key: const Key('search_input_field'),
              controller: controller,
              focusNode: focusNode,
              keyboardType: showTvDpadKeyboard
                  ? TextInputType.none
                  : TextInputType.text,
              textInputAction: TextInputAction.search,
              onChanged: onQueryChanged,
              onSubmitted: onSubmitted,
              decoration: InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm,
                  vertical: FiraSpacing.md,
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: focused ? colors.accent : colors.onSurfaceVariant,
                ),
                hintText: l10n.searchHint,
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isTv && useSystemIme)
                      IconButton(
                        key: const Key('tv_keyboard_dpad_toggle'),
                        tooltip: searchLocalizedText(
                          locale,
                          en: 'DPAD Keyboard',
                          zhHans: '遥控器键盘',
                          zhHant: '遙控器鍵盤',
                          ja: 'リモコンキーボード',
                        ),
                        onPressed: onSwitchToDpadKeyboard,
                        icon: const Icon(Icons.dialpad_rounded, size: 20),
                      ),
                    AnimatedSwitcher(
                      duration: dur,
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: ScaleTransition(scale: anim, child: child),
                      ),
                      child: controller.text.isEmpty
                          ? const SizedBox.shrink(key: ValueKey('clear_empty'))
                          : IconButton(
                              key: const Key('search_clear_btn'),
                              onPressed: onClear,
                              icon: const Icon(Icons.close_rounded),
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
