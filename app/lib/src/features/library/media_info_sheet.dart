// Infuse-style Technical Media Info Inspector Sheet.
// Displays all versions / file paths, container format, file size, resolution,
// HDR/DV badges, video codec, audio tracks, embedded & external subtitles,
// and 1-tap Copy Path.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'media_detail_hero.dart';

/// Opens the Infuse-style technical media inspector modal bottom sheet.
Future<void> showMediaInfoSheet(
  BuildContext context, {
  required FiraMediaDetail detail,
  required FiraMediaItem primaryPlayItem,
  List<FiraMediaVersion> versions = const [],
  int selectedVersionIndex = 0,
  String? resolvedPath,
  List<FiraExternalSubtitle> externalSubtitles = const [],
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: context.firaColors.surfaceElevated,
    builder: (_) => MediaInfoSheet(
      detail: detail,
      primaryPlayItem: primaryPlayItem,
      versions: versions,
      selectedVersionIndex: selectedVersionIndex,
      resolvedPath: resolvedPath,
      externalSubtitles: externalSubtitles,
    ),
  );
}

/// Structured technical media specification sheet (Infuse 8 parity).
class MediaInfoSheet extends ConsumerStatefulWidget {
  const MediaInfoSheet({
    super.key,
    required this.detail,
    required this.primaryPlayItem,
    this.versions = const [],
    this.selectedVersionIndex = 0,
    this.resolvedPath,
    this.externalSubtitles = const [],
  });

  final FiraMediaDetail detail;
  final FiraMediaItem primaryPlayItem;
  final List<FiraMediaVersion> versions;
  final int selectedVersionIndex;
  final String? resolvedPath;
  final List<FiraExternalSubtitle> externalSubtitles;

  @override
  ConsumerState<MediaInfoSheet> createState() => _MediaInfoSheetState();
}

class _MediaInfoSheetState extends ConsumerState<MediaInfoSheet> {
  String? _resolvedPath;
  List<FiraExternalSubtitle> _resolvedExternalSubs = const [];
  String? _copiedPath;

  @override
  void initState() {
    super.initState();
    _resolvedPath = widget.resolvedPath;
    _resolvedExternalSubs = widget.externalSubtitles;
    if (widget.versions.isEmpty &&
        (_resolvedPath == null || _resolvedPath!.isEmpty) &&
        widget.primaryPlayItem.id > 0) {
      Future<void>.microtask(_resolvePlaybackDetails);
    }
  }

  Future<void> _resolvePlaybackDetails() async {
    try {
      final target = await ref
          .read(firaCoreProvider)
          .resolvePlayback(widget.primaryPlayItem.id);
      if (!mounted || target == null) return;
      setState(() {
        if (target.uri.trim().isNotEmpty) {
          _resolvedPath = target.uri.trim();
        }
        if (target.externalSubtitles.isNotEmpty) {
          _resolvedExternalSubs = target.externalSubtitles;
        }
      });
    } catch (_) {}
  }

  Future<void> _copyPath(String path, AppLocalizations l10n) async {
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) return;
    setState(() => _copiedPath = path);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(l10n.mediaInfoPathCopied)),
    );
  }

  String _formatBitrate(int bps) {
    if (bps >= 1000000) {
      return '${(bps / 1000000).toStringAsFixed(1)} Mbps';
    }
    if (bps >= 1000) {
      return '${(bps / 1000).round()} kbps';
    }
    return '$bps bps';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final summary = widget.detail.summary;

    final videoStreams = widget.detail.streams
        .where((s) => s.kind.toLowerCase() == 'video')
        .toList(growable: false);
    final audioStreams = widget.detail.streams
        .where((s) => s.kind.toLowerCase() == 'audio')
        .toList(growable: false);
    final embeddedSubs = widget.detail.streams
        .where((s) => s.kind.toLowerCase() == 'subtitle' && !s.isExternal)
        .toList(growable: false);
    final streamExternalSubs = widget.detail.streams
        .where((s) => s.kind.toLowerCase() == 'subtitle' && s.isExternal)
        .toList(growable: false);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      builder: (context, scrollController) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                0,
                FiraSpacing.md,
                FiraSpacing.md,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    color: colors.cinemaCyan,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.mediaInfoTitle,
                          style: textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: FiraSpacing.xxs),
                        Text(
                          summary.year != null
                              ? '${summary.title} (${summary.year})'
                              : summary.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('media_info_close_btn'),
                    tooltip: l10n.connectClose,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.outline),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.all(FiraSpacing.lg),
                children: [
                  _buildOverviewBadges(context, summary),
                  const SizedBox(height: FiraSpacing.lg),
                  _buildFilesAndVersionsSection(context, l10n),
                  if (videoStreams.isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.lg),
                    _buildSectionCard(
                      context,
                      key: const Key('media_info_video_section'),
                      icon: Icons.videocam_rounded,
                      title: l10n.mediaInfoVideoCount(videoStreams.length),
                      children: [
                        for (var i = 0; i < videoStreams.length; i++) ...[
                          if (i > 0) Divider(color: colors.outline),
                          _buildVideoRow(context, videoStreams[i], summary),
                        ],
                      ],
                    ),
                  ],
                  if (audioStreams.isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.lg),
                    _buildSectionCard(
                      context,
                      key: const Key('media_info_audio_section'),
                      icon: Icons.audiotrack_rounded,
                      title: l10n.mediaInfoAudioCount(audioStreams.length),
                      children: [
                        for (var i = 0; i < audioStreams.length; i++) ...[
                          if (i > 0) Divider(color: colors.outline),
                          _buildAudioRow(context, audioStreams[i]),
                        ],
                      ],
                    ),
                  ],
                  const SizedBox(height: FiraSpacing.lg),
                  _buildSubtitlesSection(
                    context,
                    l10n,
                    embeddedSubs,
                    streamExternalSubs,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildOverviewBadges(BuildContext context, FiraMediaItem summary) {
    final container = widget.detail.container.trim().toUpperCase();
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs + 2,
      children: [
        if (summary.resolutionBadge?.isNotEmpty == true)
          TechBadge(label: summary.resolutionBadge!, tone: TechBadgeTone.cyan),
        if (summary.hdrBadge?.isNotEmpty == true)
          TechBadge(label: summary.hdrBadge!, tone: TechBadgeTone.gold),
        if (summary.videoCodec?.isNotEmpty == true)
          TechBadge(
            label: summary.videoCodec!.toUpperCase(),
            tone: TechBadgeTone.neutral,
          ),
        if (container.isNotEmpty) TechBadge(label: container),
        if (widget.detail.fileSize > 0)
          TechBadge(label: formatMediaFileSize(widget.detail.fileSize)),
      ],
    );
  }

  Widget _buildFilesAndVersionsSection(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    final colors = context.firaColors;
    final versions = widget.versions;

    if (versions.isNotEmpty) {
      return _buildSectionCard(
        context,
        key: const Key('media_info_versions_section'),
        icon: Icons.layers_rounded,
        title: l10n.mediaInfoVersionsCount(versions.length),
        children: [
          for (var i = 0; i < versions.length; i++) ...[
            if (i > 0) Divider(height: FiraSpacing.xl, color: colors.outline),
            _buildVersionEntry(
              context,
              l10n,
              versions[i],
              index: i,
              isSelected:
                  versions.length > 1 && i == widget.selectedVersionIndex,
            ),
          ],
        ],
      );
    }

    final summary = widget.detail.summary;
    final fallbackPath = _resolvedPath ?? summary.uid;
    final container = widget.detail.container.trim().toUpperCase();
    return _buildSectionCard(
      context,
      key: const Key('media_info_versions_section'),
      icon: Icons.insert_drive_file_outlined,
      title: l10n.mediaInfoFileSpec,
      children: [
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs,
          children: [
            if (container.isNotEmpty)
              TechBadge(label: container, tone: TechBadgeTone.cyan),
            if (widget.detail.fileSize > 0)
              TechBadge(label: formatMediaFileSize(widget.detail.fileSize)),
            if (summary.durationMs > 0)
              TechBadge(
                label: formatMediaRuntime(summary.durationMs, l10n: l10n),
              ),
          ],
        ),
        if (fallbackPath.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm),
          _buildPathRow(context, l10n, fallbackPath, index: 0),
        ],
      ],
    );
  }

  Widget _buildVersionEntry(
    BuildContext context,
    AppLocalizations l10n,
    FiraMediaVersion v, {
    required int index,
    required bool isSelected,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final resolutionLabel = v.width != null && v.height != null
        ? '${v.width}×${v.height}'
        : v.resolution;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              v.versionLabel,
              style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (isSelected)
              TechBadge(
                label: l10n.mediaInfoActiveBadge,
                tone: TechBadgeTone.flame,
              ),
            TechBadge(
              label: v.sourceKind.isNotEmpty
                  ? v.sourceKind.toUpperCase()
                  : (v.isLocal ? 'LOCAL' : 'NETWORK'),
              tone: TechBadgeTone.neutral,
            ),
          ],
        ),
        if (v.sourceName.trim().isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xxs),
          Text(
            v.sourceName,
            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: FiraSpacing.sm),
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs,
          children: [
            if (v.container.isNotEmpty)
              TechBadge(label: v.container.toUpperCase()),
            if (resolutionLabel != null && resolutionLabel.isNotEmpty)
              TechBadge(label: resolutionLabel, tone: TechBadgeTone.cyan),
            if (v.hdrType.isNotEmpty && v.hdrType.toLowerCase() != 'sdr')
              TechBadge(
                label: v.hdrType.toUpperCase(),
                tone: TechBadgeTone.gold,
              ),
            if (v.videoCodec != null && v.videoCodec!.isNotEmpty)
              TechBadge(label: v.videoCodec!.toUpperCase()),
            if (v.sizeBytes > 0)
              TechBadge(label: formatMediaFileSize(v.sizeBytes)),
            if (v.bitrateBps != null && v.bitrateBps! > 0)
              TechBadge(label: _formatBitrate(v.bitrateBps!)),
            if (v.durationMs > 0)
              TechBadge(label: formatMediaRuntime(v.durationMs, l10n: l10n)),
          ],
        ),
        if (v.path.trim().isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm),
          _buildPathRow(context, l10n, v.path.trim(), index: index),
        ],
      ],
    );
  }

  Widget _buildPathRow(
    BuildContext context,
    AppLocalizations l10n,
    String path, {
    required int index,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final copied = _copiedPath == path;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.sm + 2,
        vertical: FiraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.sm),
        border: Border.all(color: colors.outline),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              path,
              style: textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          OutlinedButton.icon(
            key: Key('media_info_copy_path_$index'),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.sm + 2,
                vertical: FiraSpacing.xs,
              ),
            ),
            onPressed: () => _copyPath(path, l10n),
            icon: Icon(
              copied ? Icons.check_rounded : Icons.copy_rounded,
              size: 15,
              color: copied ? colors.cinemaCyan : null,
            ),
            label: Text(
              copied ? l10n.mediaInfoCopied : l10n.mediaInfoCopyPath,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoRow(
    BuildContext context,
    FiraMediaStream s,
    FiraMediaItem summary,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TechBadge(
          label: s.codec.isEmpty ? 'VIDEO' : s.codec.toUpperCase(),
          tone: TechBadgeTone.cyan,
        ),
        if (s.width != null && s.height != null)
          TechBadge(
            label: '${s.width}×${s.height}',
            tone: TechBadgeTone.cyan,
          ),
        if (summary.hdrBadge?.isNotEmpty == true)
          TechBadge(label: summary.hdrBadge!, tone: TechBadgeTone.gold),
        if (s.title != null && s.title!.trim().isNotEmpty)
          Text(
            s.title!.trim(),
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        if (s.isDefault)
          const TechBadge(label: 'DEFAULT', tone: TechBadgeTone.neutral),
      ],
    );
  }

  Widget _buildAudioRow(BuildContext context, FiraMediaStream s) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TechBadge(
          label: s.codec.isEmpty ? 'AUDIO' : s.codec.toUpperCase(),
          tone: TechBadgeTone.flame,
        ),
        if (s.language != null && s.language!.trim().isNotEmpty)
          TechBadge(label: s.language!.trim().toUpperCase()),
        if (s.channels != null && s.channels! > 0)
          TechBadge(
            label: formatMediaChannels(s.channels!),
            tone: TechBadgeTone.cyan,
          ),
        if (s.title != null && s.title!.trim().isNotEmpty)
          Text(
            s.title!.trim(),
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        if (s.isDefault)
          const TechBadge(label: 'DEFAULT', tone: TechBadgeTone.neutral),
      ],
    );
  }

  Widget _buildSubtitlesSection(
    BuildContext context,
    AppLocalizations l10n,
    List<FiraMediaStream> embeddedSubs,
    List<FiraMediaStream> streamExternalSubs,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final totalCount =
        embeddedSubs.length +
        streamExternalSubs.length +
        _resolvedExternalSubs.length;

    return _buildSectionCard(
      context,
      key: const Key('media_info_subtitle_section'),
      icon: Icons.subtitles_rounded,
      title: l10n.mediaInfoSubtitlesCount(totalCount),
      children: [
        if (totalCount == 0)
          Text(
            l10n.mediaInfoNoSubtitles,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          )
        else ...[
          for (var i = 0; i < embeddedSubs.length; i++) ...[
            if (i > 0) Divider(color: colors.outline),
            _buildSubtitleStreamRow(context, l10n, embeddedSubs[i], external: false),
          ],
          for (var i = 0; i < streamExternalSubs.length; i++) ...[
            if (embeddedSubs.isNotEmpty || i > 0) Divider(color: colors.outline),
            _buildSubtitleStreamRow(
              context,
              l10n,
              streamExternalSubs[i],
              external: true,
            ),
          ],
          for (var i = 0; i < _resolvedExternalSubs.length; i++) ...[
            if (embeddedSubs.isNotEmpty ||
                streamExternalSubs.isNotEmpty ||
                i > 0)
              Divider(color: colors.outline),
            _buildExternalSubtitleRow(context, l10n, _resolvedExternalSubs[i]),
          ],
        ],
      ],
    );
  }

  Widget _buildSubtitleStreamRow(
    BuildContext context,
    AppLocalizations l10n,
    FiraMediaStream s, {
    required bool external,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TechBadge(
          label: external
              ? l10n.mediaInfoExternalBadge
              : l10n.mediaInfoEmbeddedBadge,
          tone: external ? TechBadgeTone.gold : TechBadgeTone.cyan,
        ),
        TechBadge(label: s.codec.isEmpty ? 'SUB' : s.codec.toUpperCase()),
        if (s.language != null && s.language!.trim().isNotEmpty)
          TechBadge(label: s.language!.trim().toUpperCase()),
        if (s.title != null && s.title!.trim().isNotEmpty)
          Text(
            s.title!.trim(),
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        if (s.isDefault)
          const TechBadge(label: 'DEFAULT', tone: TechBadgeTone.neutral),
        if (s.isForced)
          const TechBadge(label: 'FORCED', tone: TechBadgeTone.gold),
      ],
    );
  }

  Widget _buildExternalSubtitleRow(
    BuildContext context,
    AppLocalizations l10n,
    FiraExternalSubtitle sub,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TechBadge(
          label: l10n.mediaInfoExternalBadge,
          tone: TechBadgeTone.gold,
        ),
        if (sub.format.trim().isNotEmpty)
          TechBadge(label: sub.format.trim().toUpperCase()),
        if (sub.language != null && sub.language!.trim().isNotEmpty)
          TechBadge(label: sub.language!.trim().toUpperCase()),
        Text(
          sub.title,
          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildSectionCard(
    BuildContext context, {
    Key? key,
    required IconData icon,
    required String title,
    required List<Widget> children,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 17, color: colors.accent),
            const SizedBox(width: FiraSpacing.sm),
            Text(
              title,
              style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(FiraSpacing.md),
          decoration: BoxDecoration(
            color: colors.surfaceVariant.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(FiraRadius.lg),
            border: Border.all(color: colors.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    );
  }
}
