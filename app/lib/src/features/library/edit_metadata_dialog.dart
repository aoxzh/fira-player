// Flame Cinema inline "Edit Metadata / 编辑元数据" modal dialog.
// Allows editing title, original title, year, rating (0.0-10.0), overview,
// and external IDs (TMDB, IMDb, Bangumi) with explicit clear toggles.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../theme/theme.dart';

/// Opens the inline Edit Metadata modal for [item].
/// Returns `true` when changes were saved, or `null`/`false` if dismissed.
Future<bool?> showEditMetadataDialog(
  BuildContext context, {
  required FiraMediaItem item,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => EditMetadataDialog(item: item),
  );
}

/// Clean Flame Cinema dark modal for manually overriding media item metadata
/// and external IDs via `FiraCoreService.applyManualMetadataOverride`.
class EditMetadataDialog extends ConsumerStatefulWidget {
  const EditMetadataDialog({super.key, required this.item});

  final FiraMediaItem item;

  @override
  ConsumerState<EditMetadataDialog> createState() => _EditMetadataDialogState();
}

class _EditMetadataDialogState extends ConsumerState<EditMetadataDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _originalTitleCtrl;
  late final TextEditingController _yearCtrl;
  late final TextEditingController _ratingCtrl;
  late final TextEditingController _overviewCtrl;
  final TextEditingController _tmdbCtrl = TextEditingController();
  final TextEditingController _imdbCtrl = TextEditingController();
  final TextEditingController _bangumiCtrl = TextEditingController();

  bool _clearTmdb = false;
  bool _clearImdb = false;
  bool _clearBangumi = false;
  bool _tmdbHadText = false;
  bool _imdbHadText = false;
  bool _bangumiHadText = false;

  bool _saving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.item.title);
    _originalTitleCtrl = TextEditingController(
      text: widget.item.originalTitle ?? '',
    );
    _yearCtrl = TextEditingController(
      text: widget.item.year != null ? '${widget.item.year}' : '',
    );
    _ratingCtrl = TextEditingController(
      text: widget.item.rating != null
          ? widget.item.rating!.toStringAsFixed(1)
          : '',
    );
    _overviewCtrl = TextEditingController(text: widget.item.overview ?? '');
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _originalTitleCtrl.dispose();
    _yearCtrl.dispose();
    _ratingCtrl.dispose();
    _overviewCtrl.dispose();
    _tmdbCtrl.dispose();
    _imdbCtrl.dispose();
    _bangumiCtrl.dispose();
    super.dispose();
  }

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  Future<void> _save() async {
    if (_saving) return;
    final zh = _isZh(context);

    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() {
        _errorMessage = zh ? '标题不能为空' : 'Title cannot be empty';
      });
      return;
    }

    final yearText = _yearCtrl.text.trim();
    int? parsedYear;
    if (yearText.isNotEmpty) {
      parsedYear = int.tryParse(yearText);
      if (parsedYear == null || parsedYear < 1888 || parsedYear > 2100) {
        setState(() {
          _errorMessage = zh
              ? '请输入有效年份（1888–2100）'
              : 'Enter a valid year (1888–2100)';
        });
        return;
      }
    }

    final ratingText = _ratingCtrl.text.trim();
    double? parsedRating;
    if (ratingText.isNotEmpty) {
      parsedRating = double.tryParse(ratingText);
      if (parsedRating == null || parsedRating < 0.0 || parsedRating > 10.0) {
        setState(() {
          _errorMessage = zh
              ? '评分需在 0.0 至 10.0 之间'
              : 'Rating must be between 0.0 and 10.0';
        });
        return;
      }
    }

    int? parsedTmdbId;
    final tmdbText = _tmdbCtrl.text.trim();
    if (!_clearTmdb && tmdbText.isNotEmpty) {
      parsedTmdbId = int.tryParse(tmdbText);
      if (parsedTmdbId == null || parsedTmdbId <= 0) {
        setState(() {
          _errorMessage = zh
              ? 'TMDB ID 必须为正整数'
              : 'TMDB ID must be a positive integer';
        });
        return;
      }
    }

    String? normalizedImdbId;
    final imdbText = _imdbCtrl.text.trim();
    if (!_clearImdb && imdbText.isNotEmpty) {
      if (!RegExp(r'^tt\d{5,12}$', caseSensitive: false).hasMatch(imdbText)) {
        setState(() {
          _errorMessage = zh
              ? 'IMDb ID 格式无效（例如 tt1375666）'
              : 'Invalid IMDb ID format (e.g. tt1375666)';
        });
        return;
      }
      normalizedImdbId = imdbText.toLowerCase();
    }

    int? parsedBangumiId;
    final bgmText = _bangumiCtrl.text.trim();
    if (!_clearBangumi && bgmText.isNotEmpty) {
      parsedBangumiId = int.tryParse(bgmText);
      if (parsedBangumiId == null || parsedBangumiId <= 0) {
        setState(() {
          _errorMessage = zh
              ? 'Bangumi ID 必须为正整数'
              : 'Bangumi ID must be a positive integer';
        });
        return;
      }
    }

    final originalTitle = _originalTitleCtrl.text.trim();
    final overview = _overviewCtrl.text.trim();

    final overrideData = FiraManualMetadataOverride(
      title: title,
      originalTitle: originalTitle.isEmpty && widget.item.originalTitle == null
          ? null
          : originalTitle,
      year: parsedYear,
      overview: overview.isEmpty && widget.item.overview == null
          ? null
          : overview,
      rating: parsedRating,
      tmdbId: _clearTmdb ? null : parsedTmdbId,
      clearTmdbId: _clearTmdb,
      bangumiId: _clearBangumi ? null : parsedBangumiId,
      clearBangumiId: _clearBangumi,
      imdbId: _clearImdb ? null : normalizedImdbId,
      clearImdbId: _clearImdb,
    );

    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(firaCoreProvider)
          .applyManualMetadataOverride(widget.item.id, overrideData);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(mediaDetailProvider(widget.item.id));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildExternalIdRow({
    required BuildContext context,
    required Key fieldKey,
    required Key clearKey,
    required TextEditingController controller,
    required String label,
    required String hint,
    required bool cleared,
    required bool numeric,
    required ValueChanged<String> onChanged,
    required ValueChanged<bool> onClearToggled,
  }) {
    final zh = _isZh(context);
    final colors = context.firaColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: TextField(
            key: fieldKey,
            controller: controller,
            enabled: !_saving && !cleared,
            keyboardType: numeric ? TextInputType.number : TextInputType.text,
            onChanged: onChanged,
            decoration: InputDecoration(
              labelText: label,
              hintText: cleared ? (zh ? '保存时将清除' : 'Will be cleared') : hint,
              isDense: true,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: FiraSpacing.sm),
        FilterChip(
          key: clearKey,
          selected: cleared,
          selectedColor: colors.danger.withValues(alpha: 0.20),
          checkmarkColor: colors.danger,
          label: Text(zh ? '清除' : 'Clear'),
          onSelected: _saving ? null : onClearToggled,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final zh = _isZh(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 520;
    final maxHeight = (size.height * 0.86).clamp(360.0, 740.0);

    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: compact ? FiraSpacing.md : FiraSpacing.xl,
        vertical: FiraSpacing.lg,
      ),
      backgroundColor: colors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.xl),
        side: BorderSide(color: colors.outline),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
        child: Padding(
          padding: EdgeInsets.all(compact ? FiraSpacing.md : FiraSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.edit_note_rounded, color: colors.accent),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          zh ? '编辑元数据' : 'Edit Metadata',
                          style: textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          widget.item.title,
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
                    tooltip: zh ? '关闭' : 'Close',
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).maybePop(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Container(
                  key: const Key('edit_meta_error_banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
                    border: Border.all(
                      color: colors.danger.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: textTheme.bodySmall?.copyWith(color: colors.danger),
                  ),
                ),
              ],
              const SizedBox(height: FiraSpacing.md),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        key: const Key('edit_meta_title_field'),
                        controller: _titleCtrl,
                        enabled: !_saving,
                        decoration: InputDecoration(
                          labelText: zh ? '标题' : 'Title',
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.md),
                      TextField(
                        key: const Key('edit_meta_original_title_field'),
                        controller: _originalTitleCtrl,
                        enabled: !_saving,
                        decoration: InputDecoration(
                          labelText: zh ? '原始标题' : 'Original Title',
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.md),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('edit_meta_year_field'),
                              controller: _yearCtrl,
                              enabled: !_saving,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: zh ? '年份' : 'Year',
                                hintText: '2024',
                                isDense: true,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: FiraSpacing.md),
                          Expanded(
                            child: TextField(
                              key: const Key('edit_meta_rating_field'),
                              controller: _ratingCtrl,
                              enabled: !_saving,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: zh ? '评分 (0.0–10.0)' : 'Rating (0.0–10.0)',
                                hintText: '8.5',
                                isDense: true,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: FiraSpacing.md),
                      TextField(
                        key: const Key('edit_meta_overview_field'),
                        controller: _overviewCtrl,
                        enabled: !_saving,
                        minLines: 3,
                        maxLines: 5,
                        decoration: InputDecoration(
                          labelText: zh ? '剧情简介' : 'Overview',
                          alignLabelWithHint: true,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.lg),
                      Text(
                        zh ? '外部数据库 ID' : 'External IDs',
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        zh
                            ? '留空将保留现有 ID；勾选“清除”可解绑对应 ID。'
                            : 'Leave blank to keep current ID; toggle Clear to remove it.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      _buildExternalIdRow(
                        context: context,
                        fieldKey: const Key('edit_meta_tmdb_field'),
                        clearKey: const Key('edit_meta_clear_tmdb'),
                        controller: _tmdbCtrl,
                        label: 'TMDB ID',
                        hint: 'e.g. 27205',
                        cleared: _clearTmdb,
                        numeric: true,
                        onChanged: (v) {
                          final trimmed = v.trim();
                          setState(() {
                            if (trimmed.isNotEmpty) {
                              _tmdbHadText = true;
                              _clearTmdb = false;
                            } else if (_tmdbHadText) {
                              _clearTmdb = true;
                            }
                          });
                        },
                        onClearToggled: (v) => setState(() {
                          _clearTmdb = v;
                          if (v) _tmdbCtrl.clear();
                        }),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      _buildExternalIdRow(
                        context: context,
                        fieldKey: const Key('edit_meta_imdb_field'),
                        clearKey: const Key('edit_meta_clear_imdb'),
                        controller: _imdbCtrl,
                        label: 'IMDb ID',
                        hint: 'e.g. tt1375666',
                        cleared: _clearImdb,
                        numeric: false,
                        onChanged: (v) {
                          final trimmed = v.trim();
                          setState(() {
                            if (trimmed.isNotEmpty) {
                              _imdbHadText = true;
                              _clearImdb = false;
                            } else if (_imdbHadText) {
                              _clearImdb = true;
                            }
                          });
                        },
                        onClearToggled: (v) => setState(() {
                          _clearImdb = v;
                          if (v) _imdbCtrl.clear();
                        }),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      _buildExternalIdRow(
                        context: context,
                        fieldKey: const Key('edit_meta_bangumi_field'),
                        clearKey: const Key('edit_meta_clear_bangumi'),
                        controller: _bangumiCtrl,
                        label: 'Bangumi ID',
                        hint: 'e.g. 400602',
                        cleared: _clearBangumi,
                        numeric: true,
                        onChanged: (v) {
                          final trimmed = v.trim();
                          setState(() {
                            if (trimmed.isNotEmpty) {
                              _bangumiHadText = true;
                              _clearBangumi = false;
                            } else if (_bangumiHadText) {
                              _clearBangumi = true;
                            }
                          });
                        },
                        onClearToggled: (v) => setState(() {
                          _clearBangumi = v;
                          if (v) _bangumiCtrl.clear();
                        }),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('edit_meta_cancel_btn'),
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).maybePop(false),
                    child: Text(zh ? '取消' : 'Cancel'),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  FilledButton.icon(
                    key: const Key('edit_meta_save_btn'),
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_rounded, size: 18),
                    label: Text(zh ? '保存更改' : 'Save Changes'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
