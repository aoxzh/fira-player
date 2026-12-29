// Shared localization, safe delete/rescan actions, and modular form sections
// (Multi-Source Folder Binder & Icon/Color/Cover Appearance) for Custom Media Libraries.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_custom_library_bridge_ext.dart';
import '../../platform/fira_deep_link.dart';
import '../../theme/theme.dart';

/// Shared 4-locale copy helper for Custom Media Libraries UI.
String customLibraryLocalized(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => deepLinkLocalized(
  locale,
  en: en,
  zhHans: zhHans,
  zhHant: zhHant,
  ja: ja,
);

/// Localized label for a custom library `content_type`.
String customLibraryContentTypeLabel(Locale locale, String contentType) =>
    switch (contentType) {
      'movie' => customLibraryLocalized(
        locale,
        en: 'Movies',
        zhHans: '电影',
        zhHant: '電影',
        ja: '映画',
      ),
      'tv' => customLibraryLocalized(
        locale,
        en: 'TV Shows',
        zhHans: '剧集',
        zhHant: '劇集',
        ja: 'TV番組',
      ),
      'anime' => customLibraryLocalized(
        locale,
        en: 'Anime',
        zhHans: '动漫',
        zhHant: '動漫',
        ja: 'アニメ',
      ),
      'home_video' => customLibraryLocalized(
        locale,
        en: 'Home Videos',
        zhHans: '家庭录像',
        zhHant: '家庭錄影',
        ja: 'ホームビデオ',
      ),
      'mixed' || _ => customLibraryLocalized(
        locale,
        en: 'Mixed Media',
        zhHans: '综合媒体',
        zhHant: '綜合媒體',
        ja: 'ミックス',
      ),
    };

/// Opens a confirmation dialog and safely deletes [library].
///
/// Explicitly informs the user that deleting a custom library NEVER deletes
/// source connections, files, or media items on disk/NAS.
Future<bool> confirmAndDeleteCustomLibrary(
  BuildContext context,
  WidgetRef ref,
  FiraCustomLibrary library,
) async {
  final locale = Localizations.localeOf(context);
  final colors = context.firaColors;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('custom_library_delete_confirm_dialog'),
      title: Text(
        customLibraryLocalized(
          locale,
          en: 'Delete "${library.name}"?',
          zhHans: '删除媒体库「${library.name}」？',
          zhHant: '刪除媒體庫「${library.name}」？',
          ja: 'ライブラリ「${library.name}」を削除しますか？',
        ),
      ),
      content: Text(
        customLibraryLocalized(
          locale,
          en: 'This only removes the custom library grouping. Your media sources, folders, and video files will never be deleted.',
          zhHans: '此操作仅移除该自定义媒体库分组，绝不会删除您的媒体源、文件夹或视频文件。',
          zhHant: '此操作僅移除該自訂媒體庫分組，絕不會刪除您的媒體來源、資料夾或影片檔案。',
          ja: 'この操作はカスタムライブラリのグループのみを削除します。ソースや動画ファイルが削除されることはありません。',
        ),
      ),
      actions: [
        TextButton(
          key: const Key('custom_library_delete_cancel_btn'),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(
            customLibraryLocalized(
              locale,
              en: 'Cancel',
              zhHans: '取消',
              zhHant: '取消',
              ja: 'キャンセル',
            ),
          ),
        ),
        FilledButton(
          key: const Key('custom_library_delete_confirm_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: colors.danger,
            foregroundColor: colors.onAccent,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            customLibraryLocalized(
              locale,
              en: 'Delete Library',
              zhHans: '删除媒体库',
              zhHant: '刪除媒體庫',
              ja: 'ライブラリを削除',
            ),
          ),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  try {
    await ref.read(firaCoreProvider).deleteCustomLibrary(library.id);
    if (ref.read(activeCustomLibraryIdProvider) == library.id) {
      ref.read(activeCustomLibraryIdProvider.notifier).clear();
    }
    invalidateCustomLibraryProviders(ref);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            customLibraryLocalized(
              locale,
              en: 'Deleted library "${library.name}"',
              zhHans: '已删除媒体库「${library.name}」',
              zhHant: '已刪除媒體庫「${library.name}」',
              ja: 'ライブラリ「${library.name}」を削除しました',
            ),
          ),
        ),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('$e')));
    }
    return false;
  }
}

/// Rescans only the folders bound to [library] and invalidates library providers.
Future<FiraCustomLibraryRescanReport?> runCustomLibraryRescan(
  BuildContext context,
  WidgetRef ref,
  FiraCustomLibrary library,
) async {
  final locale = Localizations.localeOf(context);
  try {
    final report = await ref
        .read(firaCoreProvider)
        .rescanCustomLibrary(library.id);
    invalidateCustomLibraryProviders(ref);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            customLibraryLocalized(
              locale,
              en: 'Rescanned "${library.name}": +${report.added}, ~${report.updated}, -${report.removed}',
              zhHans:
                  '已重新扫描「${library.name}」：新增 ${report.added}，更新 ${report.updated}，移除 ${report.removed}',
              zhHant:
                  '已重新掃描「${library.name}」：新增 ${report.added}，更新 ${report.updated}，移除 ${report.removed}',
              ja: '「${library.name}」を再スキャンしました：追加 ${report.added}、更新 ${report.updated}、削除 ${report.removed}',
            ),
          ),
        ),
      );
    }
    return report;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('$e')));
    }
    return null;
  }
}

class CustomLibrarySectionLabel extends StatelessWidget {
  const CustomLibrarySectionLabel({super.key, required this.label, this.count});

  final String label;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Text(
          label,
          style: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: colors.onSurface,
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: FiraSpacing.xs + 2),
          Text(
            '($count)',
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// Multi-source folder binding selector (whole source OR 1+ subfolders across any source).
class CustomLibraryFolderBindingSection extends StatelessWidget {
  const CustomLibraryFolderBindingSection({
    super.key,
    required this.sources,
    required this.effectiveSource,
    required this.folders,
    required this.selectedAccent,
    required this.disabled,
    required this.onSelectSource,
    required this.onAddWholeSource,
    required this.onPickSubfolder,
    required this.onRemoveFolder,
  });

  final List<FiraSource> sources;
  final FiraSource? effectiveSource;
  final List<FiraCustomLibraryFolder> folders;
  final Color selectedAccent;
  final bool disabled;
  final ValueChanged<int> onSelectSource;
  final ValueChanged<FiraSource> onAddWholeSource;
  final ValueChanged<FiraSource> onPickSubfolder;
  final ValueChanged<FiraCustomLibraryFolder> onRemoveFolder;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomLibrarySectionLabel(
          label: customLibraryLocalized(
            locale,
            en: 'Bound Sources & Folders',
            zhHans: '关联媒体源与文件夹',
            zhHant: '關聯媒體來源與資料夾',
            ja: 'ソースとフォルダの割り当て',
          ),
          count: folders.length,
        ),
        const SizedBox(height: FiraSpacing.xs + 2),
        if (sources.isEmpty)
          FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Text(
              customLibraryLocalized(
                locale,
                en: 'No media sources configured yet. Add a Local, SMB, WebDAV, or NAS source first.',
                zhHans: '尚未添加媒体源。请先在“媒体源”中添加本地、SMB、WebDAV 或 NAS 媒体源。',
                zhHant: '尚未新增媒體來源。請先在「媒體來源」中新增本機、SMB、WebDAV 或 NAS 來源。',
                ja: 'メディアソースがありません。先にローカル・SMB・WebDAV等のソースを追加してください。',
              ),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        else
          FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: FiraSpacing.xs + 2,
                  runSpacing: FiraSpacing.xs + 2,
                  children: [
                    for (final src in sources)
                      ChoiceChip(
                        key: Key('custom_library_source_chip_${src.id}'),
                        avatar: Icon(
                          src.kind == 'local'
                              ? Icons.folder_outlined
                              : Icons.dns_outlined,
                          size: 16,
                        ),
                        label: Text(src.name),
                        selected: effectiveSource?.id == src.id,
                        onSelected: disabled
                            ? null
                            : (_) => onSelectSource(src.id),
                      ),
                  ],
                ),
                if (effectiveSource != null) ...[
                  const SizedBox(height: FiraSpacing.sm + 2),
                  Wrap(
                    spacing: FiraSpacing.sm,
                    runSpacing: FiraSpacing.xs + 2,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('custom_library_add_whole_source_btn'),
                        onPressed: disabled
                            ? null
                            : () => onAddWholeSource(effectiveSource!),
                        icon: const Icon(Icons.storage_rounded, size: 16),
                        label: Text(
                          customLibraryLocalized(
                            locale,
                            en: 'Add Whole Source',
                            zhHans: '添加整个媒体源',
                            zhHant: '加入整個媒體來源',
                            ja: 'ソース全体を追加',
                          ),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        key: const Key('custom_library_pick_subfolder_btn'),
                        onPressed: disabled
                            ? null
                            : () => onPickSubfolder(effectiveSource!),
                        icon: const Icon(
                          Icons.create_new_folder_outlined,
                          size: 16,
                        ),
                        label: Text(
                          customLibraryLocalized(
                            locale,
                            en: 'Pick Subfolder...',
                            zhHans: '选择子文件夹...',
                            zhHant: '選擇子資料夾...',
                            ja: 'サブフォルダを選択...',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        if (folders.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm),
          for (final folder in folders)
            Padding(
              padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
              child: FiraSurfaceCard(
                key: Key(
                  'custom_library_bound_folder_${folder.sourceId}_${folder.normalizedFolderPath}',
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.xs + 2,
                ),
                child: Row(
                  children: [
                    Icon(
                      folder.isWholeSource
                          ? Icons.storage_rounded
                          : Icons.folder_rounded,
                      size: 18,
                      color: selectedAccent,
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            folder.sourceName.isNotEmpty
                                ? folder.sourceName
                                : (sources
                                          .where((s) => s.id == folder.sourceId)
                                          .firstOrNull
                                          ?.name ??
                                      'Source #${folder.sourceId}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            folder.isWholeSource
                                ? customLibraryLocalized(
                                    locale,
                                    en: 'Whole source',
                                    zhHans: '整个媒体源',
                                    zhHant: '整個媒體來源',
                                    ja: 'ソース全体',
                                  )
                                : '/${folder.normalizedFolderPath}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: Key(
                        'custom_library_remove_folder_${folder.sourceId}_${folder.normalizedFolderPath}',
                      ),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                      onPressed: disabled ? null : () => onRemoveFolder(folder),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// Icon preset, accent color swatch, and auto-collage / custom cover selector.
class CustomLibraryAppearanceSection extends StatelessWidget {
  const CustomLibraryAppearanceSection({
    super.key,
    required this.icon,
    required this.accentColor,
    required this.selectedAccent,
    required this.coverMode,
    required this.customCoverPath,
    required this.disabled,
    required this.onSelectIcon,
    required this.onSelectAccentColor,
    required this.onSelectCoverMode,
    required this.onPickCustomCover,
    required this.onClearCustomCover,
  });

  final String icon;
  final String? accentColor;
  final Color selectedAccent;
  final String coverMode;
  final String? customCoverPath;
  final bool disabled;
  final ValueChanged<String> onSelectIcon;
  final ValueChanged<String?> onSelectAccentColor;
  final ValueChanged<String> onSelectCoverMode;
  final VoidCallback onPickCustomCover;
  final VoidCallback onClearCustomCover;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomLibrarySectionLabel(
          label: customLibraryLocalized(
            locale,
            en: 'Icon & Accent Color',
            zhHans: '图标与主题色',
            zhHant: '圖示與主題色',
            ja: 'アイコンとアクセントカラー',
          ),
        ),
        const SizedBox(height: FiraSpacing.xs + 2),
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs + 2,
          children: [
            for (final key in kCustomLibraryIconPresets)
              ChoiceChip(
                key: Key('custom_library_icon_$key'),
                showCheckmark: false,
                label: Icon(
                  resolveCustomLibraryIcon(key),
                  size: 18,
                  color: icon == key ? selectedAccent : colors.onSurfaceVariant,
                ),
                selected: icon == key,
                onSelected: disabled ? null : (_) => onSelectIcon(key),
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs + 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              key: const Key('custom_library_color_default'),
              label: Text(
                customLibraryLocalized(
                  locale,
                  en: 'Default',
                  zhHans: '默认',
                  zhHant: '預設',
                  ja: 'デフォルト',
                ),
              ),
              selected: accentColor == null,
              onSelected: disabled ? null : (_) => onSelectAccentColor(null),
            ),
            for (final hex in kCustomLibraryAccentPresets)
              _ColorSwatchChip(
                key: Key('custom_library_color_$hex'),
                color: parseCustomLibraryHexColor(hex) ?? colors.accent,
                selected: accentColor == hex,
                onTap: disabled ? null : () => onSelectAccentColor(hex),
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.lg),
        CustomLibrarySectionLabel(
          label: customLibraryLocalized(
            locale,
            en: 'Cover Artwork',
            zhHans: '媒体库封面',
            zhHant: '媒體庫封面',
            ja: 'カバーアート',
          ),
        ),
        const SizedBox(height: FiraSpacing.xs + 2),
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs + 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              key: const Key('custom_library_cover_auto'),
              label: Text(
                customLibraryLocalized(
                  locale,
                  en: 'Auto 2×2 Collage',
                  zhHans: '自动四宫格拼贴',
                  zhHant: '自動四宮格拼貼',
                  ja: '自動2×2コラージュ',
                ),
              ),
              selected: coverMode == 'auto_collage',
              onSelected: disabled
                  ? null
                  : (_) => onSelectCoverMode('auto_collage'),
            ),
            ChoiceChip(
              key: const Key('custom_library_cover_custom'),
              label: Text(
                customLibraryLocalized(
                  locale,
                  en: 'Custom Image',
                  zhHans: '自定义图片',
                  zhHant: '自訂圖片',
                  ja: 'カスタム画像',
                ),
              ),
              selected: coverMode == 'custom',
              onSelected: disabled ? null : (_) => onSelectCoverMode('custom'),
            ),
            if (coverMode == 'custom')
              OutlinedButton.icon(
                key: const Key('custom_library_pick_cover_btn'),
                onPressed: disabled ? null : onPickCustomCover,
                icon: const Icon(Icons.image_outlined, size: 16),
                label: Text(
                  customLibraryLocalized(
                    locale,
                    en: 'Choose Image',
                    zhHans: '选择图片',
                    zhHant: '選擇圖片',
                    ja: '画像を選択',
                  ),
                ),
              ),
          ],
        ),
        if (coverMode == 'custom' &&
            customCoverPath != null &&
            customCoverPath!.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.tag),
                child: SizedBox(
                  width: 64,
                  height: 36,
                  child: Image.file(
                    File(customCoverPath!),
                    fit: BoxFit.cover,
                    cacheWidth: 192,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.low,
                    errorBuilder: (_, _, _) => Container(
                      color: colors.surfaceVariant,
                      child: Icon(
                        Icons.image_outlined,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: Text(
                  customCoverPath!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 17),
                onPressed: disabled ? null : onClearCustomCover,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ColorSwatchChip extends StatelessWidget {
  const _ColorSwatchChip({
    super.key,
    required this.color,
    required this.selected,
    this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? colors.onSurface : colors.hairlineBorder,
            width: selected ? 2.5 : 1,
          ),
        ),
        child: selected
            ? Icon(Icons.check_rounded, size: 16, color: colors.onAccent)
            : null,
      ),
    );
  }
}
