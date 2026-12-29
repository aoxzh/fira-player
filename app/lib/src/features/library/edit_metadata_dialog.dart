// Flame Cinema inline "Edit Metadata / 编辑元数据" adaptive modal dialog.
// Allows editing title, original title, year, rating (0.0-10.0), overview,
// prefilled external IDs (TMDB, IMDb, Bangumi) with clear toggles, and
// optional `.nfo` sidecar write-back on save.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// Opens the inline Edit Metadata modal for [item].
/// Returns `true` when changes were saved, or `null`/`false` if dismissed.
Future<bool?> showEditMetadataDialog(
  BuildContext context, {
  required FiraMediaItem item,
  bool isMetadataLocked = false,
  bool initialWriteNfo = false,
}) {
  return showFiraAdaptiveDialog<bool>(
    context: context,
    builder: (_) => EditMetadataDialog(
      item: item,
      isMetadataLocked: isMetadataLocked,
      initialWriteNfo: initialWriteNfo,
    ),
  );
}

/// Clean Flame Cinema modal for manually overriding media item metadata,
/// external IDs, and optionally exporting `.nfo` via `writeNfoForItem`.
class EditMetadataDialog extends ConsumerStatefulWidget {
  const EditMetadataDialog({
    super.key,
    required this.item,
    this.isMetadataLocked = false,
    this.initialWriteNfo = false,
  });

  final FiraMediaItem item;
  final bool isMetadataLocked;
  final bool initialWriteNfo;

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
  bool _tmdbTouched = false;
  bool _imdbTouched = false;
  bool _bangumiTouched = false;
  late bool _writeNfo;

  bool _saving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _writeNfo = widget.initialWriteNfo;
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

    // Synchronous best-effort prefill from item.uid before async DB lookup completes.
    _applyExternalIds(FiraItemExternalIds.fromUid(widget.item.uid));
    unawaited(_hydrateExternalIds());
  }

  void _applyExternalIds(FiraItemExternalIds ids) {
    if (!_tmdbTouched && !_clearTmdb && ids.tmdbId != null && ids.tmdbId! > 0) {
      _tmdbCtrl.text = '${ids.tmdbId}';
      _tmdbHadText = true;
    }
    if (!_imdbTouched &&
        !_clearImdb &&
        ids.imdbId != null &&
        ids.imdbId!.isNotEmpty) {
      _imdbCtrl.text = ids.imdbId!;
      _imdbHadText = true;
    }
    if (!_bangumiTouched &&
        !_clearBangumi &&
        ids.bangumiId != null &&
        ids.bangumiId! > 0) {
      _bangumiCtrl.text = '${ids.bangumiId}';
      _bangumiHadText = true;
    }
  }

  Future<void> _hydrateExternalIds() async {
    try {
      final ids = await ref
          .read(firaCoreProvider)
          .getItemExternalIds(widget.item.id, fallbackUid: widget.item.uid);
      if (!mounted || ids.isEmpty) return;
      setState(() => _applyExternalIds(ids));
    } catch (_) {}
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
      final core = ref.read(firaCoreProvider);
      await core.applyManualMetadataOverride(widget.item.id, overrideData);
      if (_writeNfo) {
        try {
          await core.writeNfoForItem(widget.item.id, overwrite: true);
        } catch (nfoErr) {
          if (mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(content: Text(l10n.editMetaNfoWriteFailed('$nfoErr'))),
            );
          }
        }
      }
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
            ),
          ),
        ),
        const SizedBox(width: FiraSpacing.sm),
        FilterChip(
          key: clearKey,
          selected: cleared,
          selectedColor: colors.danger.withValues(alpha: 0.16),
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
    final maxHeight = (size.height * 0.86).clamp(360.0, 760.0);

    return FiraAdaptiveDialog(
      maxWidth: 560,
      maxHeight: maxHeight,
      titleText: l10n.mediaActionEditMetadata,
      subtitle: widget.item.title,
      leading: Icon(
        Icons.edit_note_rounded,
        size: 20,
        color: colors.onSurfaceVariant,
      ),
      onClose: _saving ? null : () => Navigator.of(context).maybePop(false),
      closeTooltip: l10n.connectClose,
      content: SingleChildScrollView(
        padding: EdgeInsets.all(compact ? FiraSpacing.md : FiraSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.isMetadataLocked) ...[
              FiraSurfaceCard(
                key: const Key('edit_meta_locked_notice'),
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.sm,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 16,
                      color: colors.accent,
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.mediaDetailMetadataLocked,
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            l10n.mediaDetailMetadataLockedHint,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
            ],
            if (_errorMessage != null) ...[
              FiraSurfaceCard(
                key: const Key('edit_meta_error_banner'),
                isError: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.sm,
                ),
                child: Text(
                  _errorMessage!,
                  style: textTheme.bodySmall?.copyWith(color: colors.danger),
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
            ],
            TextField(
              key: const Key('edit_meta_title_field'),
              controller: _titleCtrl,
              enabled: !_saving,
              decoration: InputDecoration(labelText: l10n.librarySortTitle),
            ),
            const SizedBox(height: FiraSpacing.md),
            TextField(
              key: const Key('edit_meta_original_title_field'),
              controller: _originalTitleCtrl,
              enabled: !_saving,
              decoration: InputDecoration(labelText: l10n.editMetaOriginalTitle),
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
                    ),
                  ),
                ),
                SizedBox(width: compact ? FiraSpacing.sm : FiraSpacing.md),
                Expanded(
                  child: TextField(
                    key: const Key('edit_meta_rating_field'),
                    controller: _ratingCtrl,
                    enabled: !_saving,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: l10n.editMetaRatingLabel,
                      hintText: '8.5',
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
              ),
            ),
            const SizedBox(height: FiraSpacing.lg),
            FiraSectionHeader(title: l10n.editMetaExternalIds),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              l10n.editMetaExternalIdsHint,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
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
                  _tmdbTouched = true;
                  if (trimmed.isNotEmpty) {
                    _tmdbHadText = true;
                    _clearTmdb = false;
                  } else if (_tmdbHadText) {
                    _clearTmdb = true;
                  }
                });
              },
              onClearToggled: (v) => setState(() {
                _tmdbTouched = true;
                _clearTmdb = v;
                if (v) _tmdbCtrl.clear();
              }),
            ),
            const SizedBox(height: FiraSpacing.sm + 2),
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
                  _imdbTouched = true;
                  if (trimmed.isNotEmpty) {
                    _imdbHadText = true;
                    _clearImdb = false;
                  } else if (_imdbHadText) {
                    _clearImdb = true;
                  }
                });
              },
              onClearToggled: (v) => setState(() {
                _imdbTouched = true;
                _clearImdb = v;
                if (v) _imdbCtrl.clear();
              }),
            ),
            const SizedBox(height: FiraSpacing.sm + 2),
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
                  _bangumiTouched = true;
                  if (trimmed.isNotEmpty) {
                    _bangumiHadText = true;
                    _clearBangumi = false;
                  } else if (_bangumiHadText) {
                    _clearBangumi = true;
                  }
                });
              },
              onClearToggled: (v) => setState(() {
                _bangumiTouched = true;
                _clearBangumi = v;
                if (v) _bangumiCtrl.clear();
              }),
            ),
            const SizedBox(height: FiraSpacing.md),
            Material(
              type: MaterialType.transparency,
              child: CheckboxListTile(
                key: const Key('edit_meta_write_nfo_checkbox'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _writeNfo,
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _writeNfo = v ?? false),
                title: Text(l10n.editMetaWriteNfoTitle),
                subtitle: Text(
                  l10n.editMetaWriteNfoSubtitle,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('edit_meta_cancel_btn'),
          onPressed: _saving ? null : () => Navigator.of(context).maybePop(false),
          child: Text(l10n.connectCancel),
        ),
        FilledButton.icon(
          key: const Key('edit_meta_save_btn'),
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox.square(
                  dimension: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_rounded, size: 17),
          label: Text(l10n.editMetaSaveChanges),
        ),
      ],
    );
  }
}
