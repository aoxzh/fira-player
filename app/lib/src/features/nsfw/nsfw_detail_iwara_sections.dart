// Modular Detail page sections for Iwara-compatible capabilities & Downloads:
// - Download quality picker dialog (`Source` / `540p` / `360p` / resolved streams)
// - Collapsible Comments section with pagination & clickable author chips
// - Collapsible Related Videos horizontal strip (blur-aware)

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_store.dart';
import 'nsfw_online_widgets.dart';

/// Prompts the user to pick a resolved stream quality (`Source`, `540p`, `360p`,
/// etc.) and returns the selected [NsfwStreamOption] for download queueing.
Future<NsfwStreamOption?> showNsfwDownloadQualityDialog(
  BuildContext context, {
  required List<NsfwStreamOption> streams,
}) {
  final nl = NsfwL10n.of(context);
  return showFiraAdaptiveDialog<NsfwStreamOption>(
    context: context,
    builder: (ctx) {
      final colors = ctx.firaColors;
      return FiraAdaptiveDialog(
        title: Text(nl.chooseDownloadQuality),
        maxWidth: 420,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < streams.length; i++) ...[
              if (i > 0) const SizedBox(height: FiraSpacing.xs),
              FiraSurfaceCard(
                padding: EdgeInsets.zero,
                child: Material(
                  type: MaterialType.transparency,
                  child: ListTile(
                    key: Key('nsfw_dl_quality_opt_$i'),
                    dense: true,
                    leading: Icon(
                      Icons.download_for_offline_outlined,
                      size: 20,
                      color: colors.accent,
                    ),
                    title: Text(streams[i].displayLabel),
                    subtitle: Text(
                      [
                        streams[i].format.toUpperCase(),
                        if (streams[i].height != null) '${streams[i].height}p',
                      ].join(' · '),
                      style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    onTap: () => Navigator.of(ctx).pop(streams[i]),
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(nl.cancel),
          ),
        ],
      );
    },
  );
}

/// Collapsible Comments section for Iwara-compatible video detail pages.
class NsfwDetailCommentsSection extends ConsumerStatefulWidget {
  const NsfwDetailCommentsSection({
    super.key,
    required this.source,
    required this.videoId,
    this.onTapAuthor,
  });

  final NsfwSourceConfig source;
  final String videoId;
  final void Function(String username, String? userId, String displayName)?
  onTapAuthor;

  @override
  ConsumerState<NsfwDetailCommentsSection> createState() =>
      _NsfwDetailCommentsSectionState();
}

class _NsfwDetailCommentsSectionState
    extends ConsumerState<NsfwDetailCommentsSection> {
  bool _expanded = false;
  bool _loading = false;
  bool _loadedOnce = false;
  String? _error;
  List<NsfwVideoComment> _comments = const [];
  int _page = 1;
  int? _total;
  bool _hasMore = false;

  Future<void> _loadComments({required bool reset}) async {
    if (_loading) return;
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      _loading = true;
      if (reset) _error = null;
    });
    try {
      final secret = ref.read(nsfwOnlineSecretsProvider)[widget.source.id];
      final res = await ref
          .read(nsfwSourceEngineProvider)
          .iwaraAdapter
          .fetchComments(
            widget.source,
            videoId: widget.videoId,
            page: nextPage,
            secret: secret,
          );
      if (!mounted) return;
      setState(() {
        _comments = reset ? res.comments : [..._comments, ...res.comments];
        _page = res.page;
        _total = res.total;
        _hasMore = res.hasMore;
        _loadedOnce = true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loadedOnce = true;
        _loading = false;
      });
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (_expanded && !_loadedOnce) {
      unawaited(_loadComments(reset: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return FiraSurfaceCard(
      key: const Key('nsfw_detail_comments_section'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('nsfw_detail_comments_toggle'),
            onTap: _toggle,
            borderRadius: BorderRadius.circular(FiraRadius.card),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm + 2,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.comment_outlined,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      _total != null
                          ? '${nl.commentsHeader} ($_total)'
                          : nl.commentsHeader,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(height: 1, color: colors.hairlineBorder),
            Padding(
              padding: const EdgeInsets.all(FiraSpacing.md),
              child: _loading && _comments.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(FiraSpacing.md),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : _error != null && _comments.isEmpty
                  ? Row(
                      children: [
                        Expanded(
                          child: Text(
                            _error!,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.danger,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => unawaited(_loadComments(reset: true)),
                          child: Text(nl.retry),
                        ),
                      ],
                    )
                  : _comments.isEmpty
                  ? Text(
                      nl.noCommentsYet,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < _comments.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: FiraSpacing.md,
                              color: colors.hairlineBorder,
                            ),
                          _CommentRow(
                            comment: _comments[i],
                            onTapAuthor: widget.onTapAuthor,
                          ),
                        ],
                        if (_hasMore) ...[
                          const SizedBox(height: FiraSpacing.sm),
                          Center(
                            child: TextButton(
                              key: const Key('nsfw_comments_load_more_btn'),
                              onPressed: _loading
                                  ? null
                                  : () => unawaited(_loadComments(reset: false)),
                              child: Text(nl.loadMore),
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CommentRow extends StatelessWidget {
  const _CommentRow({required this.comment, this.onTapAuthor});

  final NsfwVideoComment comment;
  final void Function(String username, String? userId, String displayName)?
  onTapAuthor;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final canOpenProfile =
        onTapAuthor != null &&
        comment.authorUsername != null &&
        comment.authorUsername!.isNotEmpty;

    return Column(
      key: Key('nsfw_comment_row_${comment.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            InkWell(
              onTap: canOpenProfile
                  ? () => onTapAuthor!(
                      comment.authorUsername!,
                      comment.authorId,
                      comment.authorName,
                    )
                  : null,
              child: Text(
                comment.authorName,
                style: textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: canOpenProfile ? colors.accent : colors.onSurface,
                ),
              ),
            ),
            if (comment.createdAt != null && comment.createdAt!.isNotEmpty) ...[
              const SizedBox(width: FiraSpacing.sm),
              Text(
                comment.createdAt!,
                style: textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: FiraSpacing.xs),
        Text(
          comment.body,
          style: textTheme.bodySmall?.copyWith(
            color: colors.onSurface,
            height: 1.4,
          ),
        ),
      ],
    );
  }
}

/// Collapsible Related Videos strip for Iwara-compatible detail pages.
class NsfwDetailRelatedSection extends ConsumerStatefulWidget {
  const NsfwDetailRelatedSection({
    super.key,
    required this.source,
    required this.videoId,
    required this.blurThumbnails,
    required this.onOpenVideo,
  });

  final NsfwSourceConfig source;
  final String videoId;
  final bool blurThumbnails;
  final ValueChanged<NsfwVideoSummary> onOpenVideo;

  @override
  ConsumerState<NsfwDetailRelatedSection> createState() =>
      _NsfwDetailRelatedSectionState();
}

class _NsfwDetailRelatedSectionState
    extends ConsumerState<NsfwDetailRelatedSection> {
  bool _expanded = true;
  bool _loading = true;
  List<NsfwVideoSummary> _items = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final secret = ref.read(nsfwOnlineSecretsProvider)[widget.source.id];
      final res = await ref
          .read(nsfwSourceEngineProvider)
          .iwaraAdapter
          .fetchRelatedVideos(
            widget.source,
            videoId: widget.videoId,
            secret: secret,
          );
      if (!mounted) return;
      setState(() {
        _items = res;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    if (!_loading && _items.isEmpty) return const SizedBox.shrink();

    return FiraSurfaceCard(
      key: const Key('nsfw_detail_related_section'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('nsfw_detail_related_toggle'),
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(FiraRadius.card),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm + 2,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.video_library_outlined,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      _items.isNotEmpty
                          ? '${nl.relatedVideosHeader} (${_items.length})'
                          : nl.relatedVideosHeader,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(height: 1, color: colors.hairlineBorder),
            Padding(
              padding: const EdgeInsets.all(FiraSpacing.md),
              child: _loading
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(FiraSpacing.md),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : SizedBox(
                      height: 216,
                      child: ListView.separated(
                        key: const Key('nsfw_detail_related_list'),
                        scrollDirection: Axis.horizontal,
                        itemCount: _items.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(width: FiraSpacing.sm),
                        itemBuilder: (_, idx) => SizedBox(
                          width: 210,
                          child: NsfwOnlineVideoCard(
                            key: Key('nsfw_related_card_${_items[idx].itemId}'),
                            item: _items[idx],
                            blurThumbnails: widget.blurThumbnails,
                            blurLayerKey: Key(
                              'nsfw_related_blur_${_items[idx].itemId}',
                            ),
                            onTap: () => widget.onOpenVideo(_items[idx]),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
