// GAP-07b: JSON Settings Backup & Restore card and Pre-Import Diff Preview sheet.
//
// Strictly follows design/UI_DESIGN_SPEC.md:
// - Zero hardcoded hex colors (tokens only via context.firaColors).
// - Strict 4-locale switch helper (en / zh / zh_Hant / ja).
// - Calm Obsidian Cinema card grammar with strict non-secret guarantee.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'app_updater.dart';
import 'settings_backup_service.dart';
import 'settings_card_primitives.dart';

/// Settings card for versioned non-secret JSON Settings Backup & Restore.
class SettingsBackupCard extends ConsumerStatefulWidget {
  const SettingsBackupCard({
    super.key,
    this.onSaveBackupFile,
    this.onPickBackupFile,
    this.onWriteClipboard,
    this.onReadClipboard,
    this.appVersionOverride,
    this.nowOverride,
  });

  /// Optional test hook overriding file save dialog. Returns saved path or null if cancelled.
  final Future<String?> Function(String suggestedFileName, String jsonContent)?
      onSaveBackupFile;

  /// Optional test hook overriding file picker. Returns JSON string or null if cancelled.
  final Future<String?> Function()? onPickBackupFile;

  /// Optional test hook overriding clipboard write.
  final Future<void> Function(String jsonContent)? onWriteClipboard;

  /// Optional test hook overriding clipboard read.
  final Future<String?> Function()? onReadClipboard;

  /// Optional version override for deterministic exports in tests.
  final String? appVersionOverride;

  /// Optional timestamp override for deterministic exports in tests.
  final DateTime? nowOverride;

  @override
  ConsumerState<SettingsBackupCard> createState() => _SettingsBackupCardState();
}

class _SettingsBackupCardState extends ConsumerState<SettingsBackupCard> {
  bool _busy = false;

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<SettingsBackupPayload> _buildExportPayload() {
    final core = ref.read(firaCoreProvider);
    final runtime = SettingsBackupRuntimeState.fromRef(ref);
    return exportSettingsBackup(
      core: core,
      runtimeState: runtime,
      appVersion: widget.appVersionOverride ?? kFiraAppVersion,
      now: widget.nowOverride,
    );
  }

  Future<void> _exportToFile() async {
    if (_busy) return;
    final locale = Localizations.localeOf(context);
    setState(() => _busy = true);
    try {
      final payload = await _buildExportPayload();
      final jsonText = payload.toPrettyJson();
      final dateStamp = payload.exportedAt
          .toIso8601String()
          .split('T')
          .first
          .replaceAll('-', '');
      final fileName = 'fira-settings-backup-$dateStamp.json';

      String? savedPath;
      if (widget.onSaveBackupFile != null) {
        savedPath = await widget.onSaveBackupFile!(fileName, jsonText);
      } else {
        savedPath = await _defaultSaveJsonFile(fileName, jsonText);
      }
      if (!mounted || savedPath == null) return;
      _snack(
        _t(
          locale,
          en: 'Exported ${payload.settings.length} settings to $savedPath',
          zhHans: '已导出 ${payload.settings.length} 项设置至 $savedPath',
          zhHant: '已匯出 ${payload.settings.length} 項設定至 $savedPath',
          ja: '${payload.settings.length} 件の設定を $savedPath にエクスポートしました',
        ),
      );
    } catch (e) {
      _snack(
        _t(
          locale,
          en: 'Export failed: $e',
          zhHans: '导出失败：$e',
          zhHant: '匯出失敗：$e',
          ja: 'エクスポートに失敗しました：$e',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _defaultSaveJsonFile(
    String fileName,
    String jsonText,
  ) async {
    try {
      final savedUri = await FilePicker.saveFile(
        dialogTitle: fileName,
        fileName: fileName,
        bytes: Uint8List.fromList(utf8.encode(jsonText)),
      );
      if (savedUri == null) return null;
      return savedUri.scheme == 'file'
          ? savedUri.toFilePath()
          : savedUri.toString();
    } catch (_) {
      final dir = await getApplicationDocumentsDirectory();
      final outFile = File('${dir.path}${Platform.pathSeparator}$fileName');
      await outFile.writeAsString(jsonText, flush: true);
      return outFile.path;
    }
  }

  Future<void> _copyToClipboard() async {
    if (_busy) return;
    final locale = Localizations.localeOf(context);
    setState(() => _busy = true);
    try {
      final payload = await _buildExportPayload();
      final jsonText = payload.toPrettyJson();
      if (widget.onWriteClipboard != null) {
        await widget.onWriteClipboard!(jsonText);
      } else {
        await Clipboard.setData(ClipboardData(text: jsonText));
      }
      if (!mounted) return;
      _snack(
        _t(
          locale,
          en: 'Copied ${payload.settings.length} settings (JSON v${payload.schemaVersion}) to clipboard',
          zhHans: '已复制 ${payload.settings.length} 项设置（JSON v${payload.schemaVersion}）到剪贴板',
          zhHant: '已複製 ${payload.settings.length} 項設定（JSON v${payload.schemaVersion}）到剪貼簿',
          ja: '${payload.settings.length} 件の設定（JSON v${payload.schemaVersion}）をコピーしました',
        ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromFile() async {
    if (_busy) return;
    final locale = Localizations.localeOf(context);
    setState(() => _busy = true);
    String? rawJson;
    try {
      if (widget.onPickBackupFile != null) {
        rawJson = await widget.onPickBackupFile!();
      } else {
        final picked = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['json'],
        );
        final path = picked.isEmpty ? null : picked.first.path;
        if (path != null && path.isNotEmpty) {
          rawJson = await File(path).readAsString();
        }
      }
    } catch (e) {
      _snack(
        _t(
          locale,
          en: 'Could not read backup file: $e',
          zhHans: '无法读取备份文件：$e',
          zhHant: '無法讀取備份檔案：$e',
          ja: 'バックアップファイルを読み込めませんでした：$e',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (rawJson == null || !mounted) return;
    await _previewAndRestoreJson(rawJson);
  }

  Future<void> _importFromClipboard() async {
    if (_busy) return;
    final locale = Localizations.localeOf(context);
    setState(() => _busy = true);
    String? rawJson;
    try {
      if (widget.onReadClipboard != null) {
        rawJson = await widget.onReadClipboard!();
      } else {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        rawJson = data?.text;
      }
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (rawJson == null || rawJson.trim().isEmpty) {
      _snack(
        _t(
          locale,
          en: 'Clipboard is empty — copy a Fira settings JSON backup first.',
          zhHans: '剪贴板为空，请先复制 Fira 设置备份 JSON。',
          zhHant: '剪貼簿為空，請先複製 Fira 設定備份 JSON。',
          ja: 'クリップボードが空です。先に設定バックアップ JSON をコピーしてください。',
        ),
      );
      return;
    }
    await _previewAndRestoreJson(rawJson);
  }

  Future<void> _previewAndRestoreJson(String rawJson) async {
    final locale = Localizations.localeOf(context);
    final SettingsBackupPayload payload;
    try {
      payload = parseSettingsBackupJson(rawJson);
    } on SettingsBackupParseException catch (e) {
      _snack(_formatParseError(locale, e));
      return;
    }

    final core = ref.read(firaCoreProvider);
    final runtime = SettingsBackupRuntimeState.fromRef(ref);
    final diff = await computeSettingsBackupDiff(
      core: core,
      payload: payload,
      runtimeState: runtime,
    );
    if (!mounted) return;

    final selected = await showSettingsBackupImportSheet(
      context,
      diff: diff,
    );
    if (selected == null || selected.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      final result = await restoreSettingsBackup(
        core: core,
        payload: payload,
        selectedCategories: selected,
        ref: ref,
      );
      if (!mounted) return;
      _snack(
        _t(
          locale,
          en: 'Restored ${result.restoredCount} settings successfully',
          zhHans: '已成功恢复 ${result.restoredCount} 项设置',
          zhHant: '已成功還原 ${result.restoredCount} 項設定',
          ja: '${result.restoredCount} 件の設定を復元しました',
        ),
      );
    } catch (e) {
      _snack(
        _t(
          locale,
          en: 'Restore failed (rolled back): $e',
          zhHans: '恢复失败（已自动回滚）：$e',
          zhHant: '還原失敗（已自動復原）：$e',
          ja: '復元に失敗しました（ロールバック済み）：$e',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;

    return SettingsCardSurface(
      key: const Key('settings_backup_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.settings_backup_restore_rounded,
            title: _t(
              locale,
              en: 'Settings Backup & Restore',
              zhHans: '设置备份与恢复',
              zhHant: '設定備份與還原',
              ja: '設定のバックアップと復元',
            ),
            subtitle: _t(
              locale,
              en: 'Export or import appearance, playback engine, hotkeys, and library preferences as portable JSON. API keys, tokens, passwords, and PINs are never exported.',
              zhHans: '将外观、播放引擎、快捷键与片库偏好导出或导入为版本化 JSON。API 密钥、令牌、密码与私密 PIN 绝不会被导出。',
              zhHant: '將外觀、播放引擎、快捷鍵與片庫偏好匯出或匯入為版本化 JSON。API 金鑰、權杖、密碼與私密 PIN 絕不會被匯出。',
              ja: '外観・再生エンジン・ショートカット・ライブラリ設定を JSON で保存/復元します。API キー・トークン・パスワード・PIN は一切含まれません。',
            ),
            trailing: FiraMetaTag(
              key: const Key('settings_backup_schema_badge'),
              label: 'JSON v$kSettingsBackupSchemaVersion',
              tone: FiraMetaTagTone.neutral,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Row(
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: 15,
                color: colors.success,
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
              Expanded(
                child: Text(
                  _t(
                    locale,
                    en: 'Strict non-secret allowlist · Pre-import diff preview & selective category restore',
                    zhHans: '严格非密钥白名单 · 导入前差异预览与按分类勾选恢复',
                    zhHant: '嚴格非金鑰白名單 · 匯入前差異預覽與分類勾選還原',
                    ja: '非機密ホワイトリスト準拠 · インポート前差分プレビュー＆カテゴリ選択復元',
                  ),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          SettingsGroupContainer(
            children: [
              SettingsInteractiveRow(
                key: const Key('settings_backup_export_file_row'),
                icon: Icons.file_download_outlined,
                title: _t(
                  locale,
                  en: 'Export Settings to JSON File',
                  zhHans: '导出设置为 JSON 文件',
                  zhHant: '匯出設定為 JSON 檔案',
                  ja: '設定を JSON ファイルにエクスポート',
                ),
                subtitle: _t(
                  locale,
                  en: 'Save a portable versioned backup file for migrating across devices.',
                  zhHans: '保存便携式版本化备份文件，方便跨设备迁移偏好设置。',
                  zhHant: '儲存可攜式版本化備份檔案，方便跨裝置遷移偏好設定。',
                  ja: '他端末への移行用にバージョン付きバックアップファイルを保存します。',
                ),
                enabled: !_busy,
                onTap: _exportToFile,
              ),
              SettingsInteractiveRow(
                key: const Key('settings_backup_copy_clipboard_row'),
                icon: Icons.content_copy_rounded,
                title: _t(
                  locale,
                  en: 'Copy Backup JSON to Clipboard',
                  zhHans: '复制备份 JSON 到剪贴板',
                  zhHant: '複製備份 JSON 到剪貼簿',
                  ja: 'バックアップ JSON をクリップボードにコピー',
                ),
                subtitle: _t(
                  locale,
                  en: 'Quickly share or transfer preferences without creating a file.',
                  zhHans: '无需创建文件，快速复制并在另一台设备粘贴恢复。',
                  zhHant: '無需建立檔案，快速複製並在另一台裝置貼上還原。',
                  ja: 'ファイルを作成せずに設定 JSON を素早くコピーします。',
                ),
                enabled: !_busy,
                onTap: _copyToClipboard,
              ),
              SettingsInteractiveRow(
                key: const Key('settings_backup_import_file_row'),
                icon: Icons.file_upload_outlined,
                title: _t(
                  locale,
                  en: 'Import Settings from JSON File',
                  zhHans: '从 JSON 文件导入设置',
                  zhHant: '從 JSON 檔案匯入設定',
                  ja: 'JSON ファイルから設定をインポート',
                ),
                subtitle: _t(
                  locale,
                  en: 'Validate schema, preview changed keys, and choose categories to restore.',
                  zhHans: '校验备份结构、预览变更差异并勾选需要恢复的设置分类。',
                  zhHant: '驗證備份結構、預覽變更差異並勾選要還原的設定分類。',
                  ja: 'スキーマを検証し、差分プレビューからカテゴリを選んで復元します。',
                ),
                enabled: !_busy,
                onTap: _importFromFile,
              ),
              SettingsInteractiveRow(
                key: const Key('settings_backup_import_clipboard_row'),
                icon: Icons.content_paste_go_rounded,
                title: _t(
                  locale,
                  en: 'Import from Clipboard',
                  zhHans: '从剪贴板导入设置',
                  zhHant: '從剪貼簿匯入設定',
                  ja: 'クリップボードからインポート',
                ),
                subtitle: _t(
                  locale,
                  en: 'Parse copied backup JSON and inspect diff before applying.',
                  zhHans: '解析剪贴板中的备份 JSON，并在应用前逐项核对差异。',
                  zhHant: '解析剪貼簿中的備份 JSON，並在套用前逐項核對差異。',
                  ja: 'コピー済みのバックアップ JSON を解析して差分を確認します。',
                ),
                enabled: !_busy,
                onTap: _importFromClipboard,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens the Pre-Import Diff Preview sheet and returns selected categories to
/// restore, or `null` if cancelled.
Future<Set<SettingsBackupCategory>?> showSettingsBackupImportSheet(
  BuildContext context, {
  required SettingsBackupDiff diff,
}) {
  final locale = Localizations.localeOf(context);
  return showFiraAdaptiveSheet<Set<SettingsBackupCategory>>(
    context: context,
    title: _t(
      locale,
      en: 'Review Backup Import',
      zhHans: '核对备份导入差异',
      zhHant: '核對備份匯入差異',
      ja: 'インポート差分の確認',
    ),
    sideSheetWidth: 440,
    builder: (ctx) => SettingsBackupImportSheet(
      diff: diff,
      onCancel: () => Navigator.of(ctx).pop(),
      onConfirm: (selected) => Navigator.of(ctx).pop(selected),
    ),
  );
}

/// Pre-import diff preview & selective category restore sheet.
class SettingsBackupImportSheet extends StatefulWidget {
  const SettingsBackupImportSheet({
    super.key,
    required this.diff,
    required this.onCancel,
    required this.onConfirm,
  });

  final SettingsBackupDiff diff;
  final VoidCallback onCancel;
  final ValueChanged<Set<SettingsBackupCategory>> onConfirm;

  @override
  State<SettingsBackupImportSheet> createState() =>
      _SettingsBackupImportSheetState();
}

class _SettingsBackupImportSheetState extends State<SettingsBackupImportSheet> {
  late Set<SettingsBackupCategory> _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.diff.presentCategories.toSet();
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final diff = widget.diff;
    final selectedEntries = diff.selectedEntries(_selected);
    final selectedChanged = diff.changedCountFor(_selected);

    return Material(
      key: const Key('settings_backup_diff_sheet'),
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.sm,
          FiraSpacing.lg,
          FiraSpacing.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.history_rounded,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.xs + 2),
                Expanded(
                  child: Text(
                    'v${diff.payload.appVersion} · ${diff.payload.exportedAt.toLocal().toIso8601String().substring(0, 16).replaceAll('T', ' ')}',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),
            Wrap(
              spacing: FiraSpacing.xs + 2,
              runSpacing: FiraSpacing.xs,
              children: [
                FiraMetaTag(
                  key: const Key('settings_backup_diff_changed_pill'),
                  label: _t(
                    locale,
                    en: '${diff.changedCount} changed',
                    zhHans: '${diff.changedCount} 项变更',
                    zhHant: '${diff.changedCount} 項變更',
                    ja: '${diff.changedCount} 件変更',
                  ),
                  tone: diff.changedCount > 0
                      ? FiraMetaTagTone.accent
                      : FiraMetaTagTone.neutral,
                ),
                FiraMetaTag(
                  key: const Key('settings_backup_diff_unchanged_pill'),
                  label: _t(
                    locale,
                    en: '${diff.unchangedCount} unchanged',
                    zhHans: '${diff.unchangedCount} 项相同',
                    zhHant: '${diff.unchangedCount} 項相同',
                    ja: '${diff.unchangedCount} 件同一',
                  ),
                  tone: FiraMetaTagTone.neutral,
                ),
                if (diff.skippedKeys.isNotEmpty)
                  FiraMetaTag(
                    key: const Key('settings_backup_diff_skipped_pill'),
                    label: _t(
                      locale,
                      en: '${diff.skippedKeys.length} excluded',
                      zhHans: '已拦截 ${diff.skippedKeys.length} 项非白名单键',
                      zhHant: '已攔截 ${diff.skippedKeys.length} 項非白名單鍵',
                      ja: '${diff.skippedKeys.length} 件除外済み',
                    ),
                    tone: FiraMetaTagTone.neutral,
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
            Expanded(
              child: ListView(
                children: [
                  SettingsSubLabel(
                    _t(
                      locale,
                      en: 'Categories to Restore',
                      zhHans: '选择要恢复的分类',
                      zhHant: '選擇要還原的分類',
                      ja: '復元するカテゴリを選択',
                    ),
                  ),
                  SettingsGroupContainer(
                    children: [
                      for (final cat in SettingsBackupCategory.values)
                        _buildCategoryCheckbox(context, locale, cat),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.lg),
                  SettingsSubLabel(
                    _t(
                      locale,
                      en: 'Pre-Import Diff Preview (${selectedEntries.length})',
                      zhHans: '导入前差异预览（${selectedEntries.length}）',
                      zhHant: '匯入前差異預覽（${selectedEntries.length}）',
                      ja: 'インポート前差分プレビュー（${selectedEntries.length}）',
                    ),
                  ),
                  if (selectedEntries.isEmpty)
                    FiraSurfaceCard(
                      padding: const EdgeInsets.all(FiraSpacing.md),
                      child: Text(
                        _t(
                          locale,
                          en: 'No settings selected for restore.',
                          zhHans: '当前未勾选任何可恢复的设置项。',
                          zhHant: '目前未勾選任何可還原的設定項。',
                          ja: '復元対象の設定が選択されていません。',
                        ),
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    SettingsGroupContainer(
                      children: [
                        for (final entry in selectedEntries)
                          _BackupDiffEntryRow(entry: entry, locale: locale),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              children: [
                TextButton(
                  key: const Key('settings_backup_diff_cancel_btn'),
                  onPressed: widget.onCancel,
                  child: Text(
                    _t(
                      locale,
                      en: 'Cancel',
                      zhHans: '取消',
                      zhHant: '取消',
                      ja: 'キャンセル',
                    ),
                  ),
                ),
                FilledButton.icon(
                  key: const Key('settings_backup_diff_confirm_btn'),
                  onPressed: selectedEntries.isEmpty
                      ? null
                      : () => widget.onConfirm(_selected),
                  icon: const Icon(Icons.restore_rounded, size: 17),
                  label: Text(
                    _t(
                      locale,
                      en: 'Restore ($selectedChanged/${selectedEntries.length})',
                      zhHans: '恢复（$selectedChanged/${selectedEntries.length}）',
                      zhHant: '還原（$selectedChanged/${selectedEntries.length}）',
                      ja: '復元（$selectedChanged/${selectedEntries.length}）',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryCheckbox(
    BuildContext context,
    Locale locale,
    SettingsBackupCategory category,
  ) {
    final entries = widget.diff.entriesForCategory(category);
    final changed = entries.where((e) => e.isChanged).length;
    final hasItems = entries.isNotEmpty;
    final checked = hasItems && _selected.contains(category);
    return CheckboxListTile(
      key: Key('settings_backup_cat_${category.name}'),
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: FiraSpacing.sm),
      controlAffinity: ListTileControlAffinity.leading,
      value: checked,
      onChanged: hasItems
          ? (v) => setState(() {
                if (v == true) {
                  _selected.add(category);
                } else {
                  _selected.remove(category);
                }
              })
          : null,
      title: Text(
        _categoryLabel(locale, category),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w500,
        ),
      ),
      secondary: FiraMetaTag(
        label: hasItems ? '$changed / ${entries.length}' : '0',
        tone: changed > 0 && checked
            ? FiraMetaTagTone.accent
            : FiraMetaTagTone.neutral,
      ),
    );
  }
}

class _BackupDiffEntryRow extends StatelessWidget {
  const _BackupDiffEntryRow({required this.entry, required this.locale});

  final SettingsBackupDiffEntry entry;
  final Locale locale;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final currentPreview = _summarizeValue(entry.currentValue);
    final incomingPreview = _summarizeValue(entry.incomingValue);

    return Padding(
      key: Key('settings_backup_diff_row_${entry.key}'),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm + 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  entry.key,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.xs),
              FiraMetaTag(
                label: entry.isChanged
                    ? _t(
                        locale,
                        en: 'CHANGED',
                        zhHans: '变更',
                        zhHant: '變更',
                        ja: '変更',
                      )
                    : _t(
                        locale,
                        en: 'SAME',
                        zhHans: '相同',
                        zhHant: '相同',
                        ja: '同一',
                      ),
                tone: entry.isChanged
                    ? FiraMetaTagTone.accent
                    : FiraMetaTagTone.neutral,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            entry.isChanged
                ? '$currentPreview  →  $incomingPreview'
                : incomingPreview,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  static String _summarizeValue(String? raw) {
    if (raw == null || raw.isEmpty) return '—';
    final clean = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.length <= 48) return clean;
    return '${clean.substring(0, 45)}…';
  }
}

String _categoryLabel(Locale locale, SettingsBackupCategory category) =>
    switch (category) {
      SettingsBackupCategory.appearance => _t(
        locale,
        en: 'Appearance',
        zhHans: '外观与语言',
        zhHant: '外觀與語言',
        ja: '外観と言語',
      ),
      SettingsBackupCategory.playbackEngine => _t(
        locale,
        en: 'Playback Engine',
        zhHans: '播放与渲染引擎',
        zhHant: '播放與渲染引擎',
        ja: '再生エンジン',
      ),
      SettingsBackupCategory.hotkeysAndGestures => _t(
        locale,
        en: 'Hotkeys & Gestures',
        zhHans: '快捷键与手势',
        zhHant: '快捷鍵與手勢',
        ja: 'ショートカット＆ジェスチャー',
      ),
      SettingsBackupCategory.homeAndLibrary => _t(
        locale,
        en: 'Home & Library',
        zhHans: '首页与片库',
        zhHant: '首頁與片庫',
        ja: 'ホーム＆ライブラリ',
      ),
    };

String _formatParseError(Locale locale, SettingsBackupParseException error) =>
    switch (error.code) {
      SettingsBackupParseErrorCode.unsupportedSchemaVersion => _t(
        locale,
        en: 'Unsupported backup schema version: ${error.detail}',
        zhHans: '不支持的备份架构版本：${error.detail}',
        zhHant: '不支援的備份架構版本：${error.detail}',
        ja: '未対応のバックアップスキーマバージョンです：${error.detail}',
      ),
      _ => _t(
        locale,
        en: 'Invalid settings backup JSON: ${error.detail}',
        zhHans: '无效的设置备份 JSON：${error.detail}',
        zhHant: '無效的設定備份 JSON：${error.detail}',
        ja: '無効な設定バックアップ JSON です：${error.detail}',
      ),
    };

String _t(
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
