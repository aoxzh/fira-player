// Flame Cinema inline "Edit Metadata / 编辑元数据" modal dialog.
// Allows editing title, original title, year, rating (0.0-10.0), overview,
// and external IDs (TMDB, IMDb, Bangumi) with explicit clear toggles.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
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

  Future<void> _save() async {
    if (_saving) return;
    final l10n = AppLocalizations.of(context);

    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _errorMessage = l10n.editMetaTitleEmptyError);
      return;
    }

    final yearText = _yearCtrl.text.trim();
    int? parsedYear;
    if (yearText.isNotEmpty) {
      parsedYear = int.tryParse(yearText);
      if (parsedYear == null || parsedYear < 1888 || parsedYear > 2100) {
        setState(() => _errorMessage = l10n.editMetaInvalidYearError);
        return;
      }
    }

    final ratingText = _ratingCtrl.text.trim();
    double? parsedRating;
    if (ratingText.isNotEmpty) {
      parsedRating = double.tryParse(ratingText);
      if (parsedRating == null || parsedRating < 0.0 || parsedRating > 10.0) {
        setState(() => _errorMessage = l10n.editMetaInvalidRatingError);
        return;
      }
    }

    int? parsedTmdbId;
    final tmdbText = _tmdbCtrl.text.trim();
    if (!_clearTmdb && tmdbText.isNotEmpty) {
      parsedTmdbId = int.tryParse(tmdbText);
      if (parsedTmdbId == null || parsedTmdbId <= 0) {
        setState(() => _errorMessage = l10n.editMetaInvalidTmdbError);
        return;
      }
    }

    String? normalizedImdbId;
    final imdbText = _imdbCtrl.text.trim();
    if (!_clearImdb && imdbText.isNotEmpty) {
      if (!RegExp(r'^tt\d{5,12}$', caseSensitive: false).hasMatch(imdbText)) {
        setState(() => _errorMessage = l10n.editMetaInvalidImdbError);
        return;
      }
      normalizedImdbId = imdbText.toLowerCase();
    }

    int? parsedBangumiId;
    final bgmText = _bangumiCtrl.text.trim();
    if (!_clearBangumi && bgmText.isNotEmpty) {
      parsedBangumiId = int.tryParse(bgmText);
      if (parsedBangumiId == null || parsedBangumiId <= 0) {
        setState(() => _errorMessage = l10n.editMetaInvalidBangumiError);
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
    final l10n = AppLocalizations.of(context);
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
              hintText: cleared ? l10n.editMetaWillBeCleared : hint,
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
          label: Text(l10n.commonClear),
          onSelected: _saving ? null : onClearToggled,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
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
                          l10n.mediaActionEditMetadata,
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
                    tooltip: l10n.connectClose,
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
                          labelText: l10n.librarySortTitle,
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
                          labelText: l10n.editMetaOriginalTitle,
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
                                labelText: l10n.libraryYear,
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
                                labelText: l10n.editMetaRatingLabel,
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
                          labelText: l10n.mediaDetailOverview,
                          alignLabelWithHint: true,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.lg),
                      Text(
                        l10n.editMetaExternalIds,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        l10n.editMetaExternalIdsHint,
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
                    child: Text(l10n.connectCancel),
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
                    label: Text(l10n.editMetaSaveChanges),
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
