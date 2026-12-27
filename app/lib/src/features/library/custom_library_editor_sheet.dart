// Adaptive Custom Media Library Editor Sheet + Multi-Source Folder Picker.

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_custom_library_bridge_ext.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../sources/remote_folder_picker.dart';
import 'custom_library_editor_sections.dart';

export 'custom_library_editor_sections.dart'
    show
        confirmAndDeleteCustomLibrary,
        customLibraryContentTypeLabel,
        customLibraryLocalized,
        runCustomLibraryRescan;

/// Result returned by [showCustomLibraryEditorSheet].
@immutable
class CustomLibraryEditorResult {
  const CustomLibraryEditorResult({
    this.savedLibrary,
    this.rescanReport,
    this.deletedLibraryId,
  });

  final FiraCustomLibrary? savedLibrary;
  final FiraCustomLibraryRescanReport? rescanReport;
  final int? deletedLibraryId;
}

/// Opens the adaptive Create/Edit Custom Media Library sheet.
Future<CustomLibraryEditorResult?> showCustomLibraryEditorSheet(
  BuildContext context, {
  FiraCustomLibrary? existing,
  Future<String?> Function()? onPickCustomCoverForTest,
}) {
  return showFiraAdaptiveSheet<CustomLibraryEditorResult>(
    context: context,
    sideSheetWidth: 480,
    maxDialogWidth: 560,
    builder: (_) => CustomLibraryEditorSheet(
      existing: existing,
      onPickCustomCoverForTest: onPickCustomCoverForTest,
    ),
  );
}

class CustomLibraryEditorSheet extends ConsumerStatefulWidget {
  const CustomLibraryEditorSheet({
    super.key,
    this.existing,
    @visibleForTesting this.onPickCustomCoverForTest,
  });

  final FiraCustomLibrary? existing;
  @visibleForTesting
  final Future<String?> Function()? onPickCustomCoverForTest;

  @override
  ConsumerState<CustomLibraryEditorSheet> createState() =>
      _CustomLibraryEditorSheetState();
}

class _CustomLibraryEditorSheetState
    extends ConsumerState<CustomLibraryEditorSheet> {
  late final TextEditingController _nameController;
  late String _contentType;
  late String _icon;
  String? _accentColor;
  late String _coverMode;
  String? _customCoverPath;
  String? _defaultViewMode;
  late bool _showOnHome;
  late bool _strictKind;
  late bool _hideForKids;
  late Set<int> _allowedProfileIds;
  late List<FiraCustomLibraryFolder> _folders;
  late bool _scanOnSave;
  int? _selectedSourceId;
  bool _saving = false;
  String? _validationError;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    _nameController = TextEditingController(text: ex?.name ?? '');
    _contentType = ex?.contentType ?? 'mixed';
    _icon = ex?.icon ?? 'video_library';
    _accentColor = ex?.accentColor;
    _coverMode = ex?.coverMode ?? 'auto_collage';
    _customCoverPath = ex?.customCoverPath;
    _defaultViewMode = ex?.defaultViewMode;
    _showOnHome = ex?.showOnHome ?? true;
    _strictKind = ex?.strictKind ?? false;
    _hideForKids = ex?.hideForKids ?? false;
    _allowedProfileIds = {...(ex?.allowedProfileIds ?? const <int>[])};
    _folders = List<FiraCustomLibraryFolder>.of(
      ex?.folders ?? const <FiraCustomLibraryFolder>[],
    );
    _scanOnSave = ex == null;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _addFolderBinding(FiraSource source, String rawPath) {
    final normalized = normalizeCustomLibraryFolderPath(rawPath);
    final candidate = FiraCustomLibraryFolder(
      sourceId: source.id,
      sourceName: source.name,
      sourceKind: source.kind,
      folderPath: normalized,
    );
    if (_folders.any(
      (f) =>
          f.sourceId == candidate.sourceId &&
          f.normalizedFolderPath == candidate.normalizedFolderPath,
    )) {
      return;
    }
    setState(() {
      _folders = [..._folders, candidate];
      _validationError = null;
      if (_isEditing) _scanOnSave = true;
    });
  }

  void _removeFolderBinding(FiraCustomLibraryFolder folder) {
    setState(() {
      _folders = _folders
          .where(
            (f) =>
                !(f.sourceId == folder.sourceId &&
                    f.normalizedFolderPath == folder.normalizedFolderPath),
          )
          .toList(growable: false);
    });
  }

  Future<void> _pickSubfolderForSource(FiraSource source) async {
    final locale = Localizations.localeOf(context);
    final picked = await showRemoteFolderPicker(
      context,
      initialPath: normalizeRemotePath(source.rootPath),
      title: customLibraryLocalized(
        locale,
        en: 'Pick Folder — ${source.name}',
        zhHans: '选择子文件夹 — ${source.name}',
        zhHant: '選擇子資料夾 — ${source.name}',
        ja: 'フォルダを選択 — ${source.name}',
      ),
      load: (path) =>
          ref.read(firaCoreProvider).browseSavedSource(source.id, path: path),
    );
    if (!mounted || picked == null) return;
    _addFolderBinding(source, picked);
  }

  Future<void> _pickCustomCover() async {
    String? pickedPath;
    if (widget.onPickCustomCoverForTest != null) {
      pickedPath = await widget.onPickCustomCoverForTest!();
    } else {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      pickedPath = picked.isEmpty ? null : picked.first.path;
    }
    if (!mounted || pickedPath == null || pickedPath.trim().isEmpty) return;
    setState(() {
      _coverMode = 'custom';
      _customCoverPath = pickedPath!.trim();
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final locale = Localizations.localeOf(context);
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _validationError = customLibraryLocalized(
          locale,
          en: 'Please enter a library name.',
          zhHans: '请输入媒体库名称。',
          zhHant: '請輸入媒體庫名稱。',
          ja: 'ライブラリ名を入力してください。',
        );
      });
      return;
    }
    if (_folders.isEmpty) {
      setState(() {
        _validationError = customLibraryLocalized(
          locale,
          en: 'Bind at least one source or subfolder.',
          zhHans: '请至少绑定一个媒体源或子文件夹。',
          zhHant: '請至少綁定一個媒體來源或子資料夾。',
          ja: '少なくとも1つのソースまたはフォルダを選択してください。',
        );
      });
      return;
    }

    setState(() {
      _saving = true;
      _validationError = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final input = FiraCustomLibraryInput(
        name: name,
        contentType: _contentType,
        icon: _icon,
        accentColor: _accentColor,
        coverMode: _coverMode,
        customCoverPath: _coverMode == 'custom' ? _customCoverPath : null,
        defaultViewMode: _defaultViewMode,
        showOnHome: _showOnHome,
        strictKind: _strictKind,
        hideForKids: _hideForKids,
        allowedProfileIds: _allowedProfileIds.toList(growable: false),
        folders: _folders,
      );
      final saved = _isEditing
          ? await core.updateCustomLibrary(widget.existing!.id, input)
          : await core.createCustomLibrary(input);
      FiraCustomLibraryRescanReport? report;
      if (_scanOnSave && saved.id > 0) {
        try {
          report = await core.rescanCustomLibrary(saved.id);
        } catch (_) {}
      }
      invalidateCustomLibraryProviders(ref);
      if (!mounted) return;
      Navigator.of(context).pop(
        CustomLibraryEditorResult(savedLibrary: saved, rescanReport: report),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _validationError = '$e';
      });
    }
  }

  Future<void> _deleteExisting() async {
    final existing = widget.existing;
    if (existing == null || _saving) return;
    final deleted = await confirmAndDeleteCustomLibrary(context, ref, existing);
    if (deleted && mounted) {
      Navigator.of(
        context,
      ).pop(CustomLibraryEditorResult(deletedLibraryId: existing.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final sources =
        ref.watch(sourcesProvider).asData?.value ?? const <FiraSource>[];
    final profiles =
        ref.watch(familyProfilesProvider).asData?.value ??
        const <FiraUserProfile>[];

    final effectiveSource =
        sources.where((s) => s.id == _selectedSourceId).firstOrNull ??
        sources.firstOrNull;
    final selectedAccent =
        parseCustomLibraryHexColor(_accentColor) ?? colors.accent;

    return Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        FiraSheetHeader(
          title: _isEditing
              ? customLibraryLocalized(
                  locale,
                  en: 'Edit Custom Library',
                  zhHans: '编辑自定义媒体库',
                  zhHant: '編輯自訂媒體庫',
                  ja: 'カスタムライブラリを編集',
                )
              : customLibraryLocalized(
                  locale,
                  en: 'Create Custom Library',
                  zhHans: '新建自定义媒体库',
                  zhHant: '建立自訂媒體庫',
                  ja: 'カスタムライブラリを作成',
                ),
          subtitle: customLibraryLocalized(
            locale,
            en: 'Group folders across any of your sources into a dedicated library.',
            zhHans: '将任意媒体源中的文件夹组合为独立媒体库。',
            zhHant: '將任意媒體來源中的資料夾組合為獨立媒體庫。',
            ja: '複数ソースのフォルダをまとめて専用ライブラリを作成します。',
          ),
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: selectedAccent.withValues(alpha: 0.18),
            child: Icon(
              resolveCustomLibraryIcon(_icon),
              color: selectedAccent,
              size: 19,
            ),
          ),
          onClose: _saving ? null : () => Navigator.of(context).maybePop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.lg,
              FiraSpacing.md,
              FiraSpacing.lg,
              FiraSpacing.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_validationError != null) ...[
                  Container(
                    key: const Key('custom_library_validation_error'),
                    padding: const EdgeInsets.all(FiraSpacing.sm + 2),
                    decoration: BoxDecoration(
                      color: colors.danger.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(FiraRadius.control),
                      border: Border.all(
                        color: colors.danger.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      _validationError!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.md),
                ],
                TextField(
                  key: const Key('custom_library_name_field'),
                  controller: _nameController,
                  enabled: !_saving,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: customLibraryLocalized(
                      locale,
                      en: 'Library Name',
                      zhHans: '媒体库名称',
                      zhHant: '媒體庫名稱',
                      ja: 'ライブラリ名',
                    ),
                    hintText: customLibraryLocalized(
                      locale,
                      en: 'e.g. 4K Remux, Anime, Documentaries',
                      zhHans: '例如：4K 原盘、动漫、纪录片、家庭录像',
                      zhHant: '例如：4K 原盤、動漫、紀錄片、家庭錄影',
                      ja: '例：4K映画、アニメ、ドキュメンタリー',
                    ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.lg),
                CustomLibrarySectionLabel(
                  label: customLibraryLocalized(
                    locale,
                    en: 'Content Type',
                    zhHans: '内容类型',
                    zhHant: '內容類型',
                    ja: 'コンテンツ種別',
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs + 2),
                Wrap(
                  spacing: FiraSpacing.xs + 2,
                  runSpacing: FiraSpacing.xs + 2,
                  children: [
                    for (final ct in kCustomLibraryContentTypes)
                      ChoiceChip(
                        key: Key('custom_library_content_type_$ct'),
                        label: Text(customLibraryContentTypeLabel(locale, ct)),
                        selected: _contentType == ct,
                        onSelected: _saving
                            ? null
                            : (_) => setState(() => _contentType = ct),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.lg),
                CustomLibraryFolderBindingSection(
                  sources: sources,
                  effectiveSource: effectiveSource,
                  folders: _folders,
                  selectedAccent: selectedAccent,
                  disabled: _saving,
                  onSelectSource: (id) =>
                      setState(() => _selectedSourceId = id),
                  onAddWholeSource: (src) => _addFolderBinding(src, ''),
                  onPickSubfolder: (src) =>
                      unawaited(_pickSubfolderForSource(src)),
                  onRemoveFolder: _removeFolderBinding,
                ),
                const SizedBox(height: FiraSpacing.lg),
                CustomLibraryAppearanceSection(
                  icon: _icon,
                  accentColor: _accentColor,
                  selectedAccent: selectedAccent,
                  coverMode: _coverMode,
                  customCoverPath: _customCoverPath,
                  disabled: _saving,
                  onSelectIcon: (v) => setState(() => _icon = v),
                  onSelectAccentColor: (v) => setState(() => _accentColor = v),
                  onSelectCoverMode: (v) => setState(() => _coverMode = v),
                  onPickCustomCover: () => unawaited(_pickCustomCover()),
                  onClearCustomCover: () =>
                      setState(() => _customCoverPath = null),
                ),
                const SizedBox(height: FiraSpacing.lg),
                CustomLibrarySectionLabel(
                  label: customLibraryLocalized(
                    locale,
                    en: 'Default View Mode',
                    zhHans: '默认视图模式',
                    zhHant: '預設檢視模式',
                    ja: 'デフォルト表示モード',
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs + 2),
                Wrap(
                  spacing: FiraSpacing.xs + 2,
                  runSpacing: FiraSpacing.xs + 2,
                  children: [
                    for (final entry in <(String?, String)>[
                      (
                        null,
                        customLibraryLocalized(
                          locale,
                          en: 'Auto',
                          zhHans: '跟随全局',
                          zhHant: '跟隨全域',
                          ja: '自動',
                        ),
                      ),
                      (
                        'grid',
                        customLibraryLocalized(
                          locale,
                          en: 'Poster Grid',
                          zhHans: '海报墙',
                          zhHant: '海報牆',
                          ja: 'ポスター',
                        ),
                      ),
                      (
                        'backdrop',
                        customLibraryLocalized(
                          locale,
                          en: 'Backdrop Wall',
                          zhHans: '横图墙',
                          zhHant: '橫圖牆',
                          ja: 'バックドロップ',
                        ),
                      ),
                      (
                        'list',
                        customLibraryLocalized(
                          locale,
                          en: 'List',
                          zhHans: '列表',
                          zhHant: '清單',
                          ja: 'リスト',
                        ),
                      ),
                      (
                        'folder',
                        customLibraryLocalized(
                          locale,
                          en: 'Folders',
                          zhHans: '文件夹',
                          zhHant: '資料夾',
                          ja: 'フォルダ',
                        ),
                      ),
                    ])
                      ChoiceChip(
                        key: Key(
                          'custom_library_view_mode_${entry.$1 ?? 'auto'}',
                        ),
                        label: Text(entry.$2),
                        selected: _defaultViewMode == entry.$1,
                        onSelected: _saving
                            ? null
                            : (_) => setState(() => _defaultViewMode = entry.$1),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                SwitchListTile.adaptive(
                  key: const Key('custom_library_show_on_home_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    customLibraryLocalized(
                      locale,
                      en: 'Show on Home Screen',
                      zhHans: '在首页“我的媒体库”显示',
                      zhHant: '在首頁「我的媒體庫」顯示',
                      ja: 'ホーム画面に表示',
                    ),
                  ),
                  value: _showOnHome,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _showOnHome = v),
                ),
                SwitchListTile.adaptive(
                  key: const Key('custom_library_strict_kind_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    customLibraryLocalized(
                      locale,
                      en: 'Strict Content Type Filter',
                      zhHans: '严格按内容类型筛选',
                      zhHant: '嚴格按內容類型篩選',
                      ja: 'コンテンツ種別で厳密に絞り込む',
                    ),
                  ),
                  subtitle: Text(
                    customLibraryLocalized(
                      locale,
                      en: 'Off by default so unscraped files in bound folders remain visible.',
                      zhHans: '默认关闭，确保未刮削的本地文件也会显示在绑定的媒体库中。',
                      zhHant: '預設關閉，確保未刮削的檔案也會顯示在綁定的媒體庫中。',
                      ja: 'オフの場合、未スクレイプの動画も表示されます。',
                    ),
                  ),
                  value: _strictKind,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _strictKind = v),
                ),
                SwitchListTile.adaptive(
                  key: const Key('custom_library_hide_for_kids_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    customLibraryLocalized(
                      locale,
                      en: 'Hide for Kids Profiles',
                      zhHans: '对儿童成员隐藏',
                      zhHant: '對兒童成員隱藏',
                      ja: 'キッズプロフィールでは非表示',
                    ),
                  ),
                  value: _hideForKids,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _hideForKids = v),
                ),
                if (profiles.length > 1) ...[
                  const SizedBox(height: FiraSpacing.sm),
                  CustomLibrarySectionLabel(
                    label: customLibraryLocalized(
                      locale,
                      en: 'Visible Profiles (Empty = All)',
                      zhHans: '可见家庭成员（不选则全部可见）',
                      zhHant: '可見家庭成員（不選則全部可見）',
                      ja: '表示するプロフィール（未選択で全員）',
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.xs + 2),
                  Wrap(
                    spacing: FiraSpacing.xs + 2,
                    runSpacing: FiraSpacing.xs + 2,
                    children: [
                      for (final p in profiles)
                        FilterChip(
                          key: Key('custom_library_profile_${p.id}'),
                          label: Text(p.name),
                          selected: _allowedProfileIds.contains(p.id),
                          onSelected: _saving
                              ? null
                              : (selected) => setState(() {
                                  if (selected) {
                                    _allowedProfileIds.add(p.id);
                                  } else {
                                    _allowedProfileIds.remove(p.id);
                                  }
                                }),
                        ),
                    ],
                  ),
                ],
                SwitchListTile.adaptive(
                  key: const Key('custom_library_scan_on_save_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    customLibraryLocalized(
                      locale,
                      en: 'Scan bound folders on save',
                      zhHans: '保存后立即扫描所选文件夹',
                      zhHant: '儲存後立即掃描所選資料夾',
                      ja: '保存時にバインド済みフォルダをスキャン',
                    ),
                  ),
                  value: _scanOnSave,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _scanOnSave = v),
                ),
              ],
            ),
          ),
        ),
        FiraSheetFooter(
          leading: _isEditing
              ? TextButton.icon(
                  key: const Key('custom_library_editor_delete_btn'),
                  onPressed: _saving ? null : _deleteExisting,
                  style: TextButton.styleFrom(foregroundColor: colors.danger),
                  icon: const Icon(Icons.delete_outline_rounded, size: 17),
                  label: Text(
                    customLibraryLocalized(
                      locale,
                      en: 'Delete',
                      zhHans: '删除',
                      zhHant: '刪除',
                      ja: '削除',
                    ),
                  ),
                )
              : null,
          children: [
            TextButton(
              key: const Key('custom_library_editor_cancel_btn'),
              onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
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
            FilledButton.icon(
              key: const Key('custom_library_editor_save_btn'),
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 17),
              label: Text(
                customLibraryLocalized(
                  locale,
                  en: _isEditing ? 'Save Changes' : 'Create Library',
                  zhHans: _isEditing ? '保存修改' : '创建媒体库',
                  zhHant: _isEditing ? '儲存變更' : '建立媒體庫',
                  ja: _isEditing ? '変更を保存' : '作成',
                ),
              ),
            ),
          ],
        ),
      ],
      ),
    );
  }
}
