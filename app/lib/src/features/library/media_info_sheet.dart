// Infuse-style Technical Media Info Inspector Sheet.
// Displays all versions / file paths, container format, file size, resolution,
// HDR/DV badges, video codec, audio tracks, embedded & external subtitles,
// and 1-tap Copy Path inside a unified FiraAdaptiveSheet.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'media_detail_hero.dart';

/// Opens the Infuse-style technical media inspector adaptive sheet.
Future<void> showMediaInfoSheet(
  BuildContext context, {
  required FiraMediaDetail detail,
  required FiraMediaItem primaryPlayItem,
  List<FiraMediaVersion> versions = const [],
  int selectedVersionIndex = 0,
  String? resolvedPath,
  List<FiraExternalSubtitle> externalSubtitles = const [],
}) {
  final l10n = AppLocalizations.of(context);
  final summary = detail.summary;
  final subtitle = summary.year != null
      ? '${summary.title} (${summary.year})'
      : summary.title;

  return showFiraAdaptiveSheet<void>(
    context: context,
    title: l10n.mediaInfoTitle,
    subtitle: subtitle,
    sideSheetWidth: 440,
    builder: (_) => MediaInfoSheet(
      detail: detail,
      primaryPlayItem: primaryPlayItem,
      versions: versions,
      selectedVersionIndex: selectedVersionIndex,
      resolvedPath: resolvedPath,
      externalSubtitles: externalSubtitles,
      embeddedInAdaptiveSheet: true,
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
    this.embeddedInAdaptiveSheet = false,
  });

  final FiraMediaDetail detail;
  final FiraMediaItem primaryPlayItem;
  final List<FiraMediaVersion> versions;
  final int selectedVersionIndex;
  final String? resolvedPath;
  final List<FiraExternalSubtitle> externalSubtitles;
  final bool embeddedInAdaptiveSheet;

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

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embeddedInAdaptiveSheet)
          FiraSheetHeader(
            title: l10n.mediaInfoTitle,
            subtitle: summary.year != null
                ? '${summary.title} (${summary.year})'
                : summary.title,
            onClose: () => Navigator.of(context).maybePop(),
            closeButtonKey: const Key('media_info_close_btn'),
            closeTooltip: l10n.connectClose,
          ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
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
                  title: l10n.mediaInfoVideoCount(videoStreams.length),
                  children: [
                    for (var i = 0; i < videoStreams.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: FiraSpacing.lg,
                          color: colors.hairlineBorder,
                        ),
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
                  title: l10n.mediaInfoAudioCount(audioStreams.length),
                  children: [
                    for (var i = 0; i < audioStreams.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: FiraSpacing.lg,
                          color: colors.hairlineBorder,
                        ),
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
  }

  Widget _buildOverviewBadges(BuildContext context, FiraMediaItem summary) {
    final container = widget.detail.container.trim().toUpperCase();
    final tags = <String>[
      if (summary.resolutionBadge?.isNotEmpty == true) summary.resolutionBadge!,
      if (summary.hdrBadge?.isNotEmpty == true) summary.hdrBadge!,
      if (summary.videoCodec?.isNotEmpty == true)
        summary.videoCodec!.toUpperCase(),
      if (container.isNotEmpty) container,
      if (widget.detail.fileSize > 0)
        formatMediaFileSize(widget.detail.fileSize),
    ];
    if (tags.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs + 2,
      children: [for (final t in tags.take(5)) FiraMetaTag(label: t)],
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
        title: l10n.mediaInfoVersionsCount(versions.length),
        children: [
          for (var i = 0; i < versions.length; i++) ...[
            if (i > 0)
              Divider(height: FiraSpacing.xl, color: colors.hairlineBorder),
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
    final metaLine = <String>[
      if (container.isNotEmpty) container,
      if (widget.detail.fileSize > 0)
        formatMediaFileSize(widget.detail.fileSize),
      if (summary.durationMs > 0)
        formatMediaRuntime(summary.durationMs, l10n: l10n),
    ].join(' · ');

    return _buildSectionCard(
      context,
      key: const Key('media_info_versions_section'),
      title: l10n.mediaInfoFileSpec,
      children: [
        if (metaLine.isNotEmpty)
          Text(
            metaLine,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        if (fallbackPath.isNotEmpty) ...[
          if (metaLine.isNotEmpty) const SizedBox(height: FiraSpacing.sm),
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

    final primaryTags = <FiraMetaTag>[
      if (isSelected)
        FiraMetaTag(
          label: l10n.mediaInfoActiveBadge,
          tone: FiraMetaTagTone.accent,
        ),
      FiraMetaTag(
        label: v.sourceKind.isNotEmpty
            ? v.sourceKind.toUpperCase()
            : (v.isLocal ? 'LOCAL' : 'NETWORK'),
      ),
      if (v.hdrType.isNotEmpty && v.hdrType.toLowerCase() != 'sdr')
        FiraMetaTag(label: v.hdrType.toUpperCase()),
    ];

    final specParts = <String>[
      if (v.container.isNotEmpty) v.container.toUpperCase(),
      if (resolutionLabel != null && resolutionLabel.isNotEmpty)
        resolutionLabel,
      if (v.videoCodec != null && v.videoCodec!.isNotEmpty)
        v.videoCodec!.toUpperCase(),
      if (v.sizeBytes > 0) formatMediaFileSize(v.sizeBytes),
      if (v.bitrateBps != null && v.bitrateBps! > 0)
        _formatBitrate(v.bitrateBps!),
      if (v.durationMs > 0) formatMediaRuntime(v.durationMs, l10n: l10n),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              v.versionLabel,
              style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            ...primaryTags.take(3),
          ],
        ),
        if (v.sourceName.trim().isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xxs),
          Text(
            v.sourceName,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        if (specParts.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xs + 2),
          Text(
            specParts.join(' · '),
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
        if (v.path.trim().isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm + 2),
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

    final copyButton = OutlinedButton.icon(
      key: Key('media_info_copy_path_$index'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 34),
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.sm + 2,
          vertical: FiraSpacing.xs,
        ),
      ),
      onPressed: () => _copyPath(path, l10n),
      icon: Icon(
        copied ? Icons.check_rounded : Icons.copy_rounded,
        size: 14,
        color: copied ? colors.success : colors.onSurfaceVariant,
      ),
      label: Text(copied ? l10n.mediaInfoCopied : l10n.mediaInfoCopyPath),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: LayoutBuilder(
        builder: (ctx, constraints) {
          if (constraints.maxWidth < 300) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SelectableText(
                  path,
                  style: textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Align(alignment: Alignment.centerRight, child: copyButton),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: SelectableText(
                  path,
                  style: textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              copyButton,
            ],
          );
        },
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
    final resolutionText = s.width != null && s.height != null
        ? '${s.width}×${s.height}'
        : null;
    final metaParts = <String>[
      if (s.title != null && s.title!.trim().isNotEmpty) s.title!.trim(),
      if (s.isDefault) 'DEFAULT',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FiraMetaTag(
              label: s.codec.isEmpty ? 'VIDEO' : s.codec.toUpperCase(),
            ),
            if (resolutionText != null) FiraMetaTag(label: resolutionText),
            if (summary.hdrBadge?.isNotEmpty == true)
              FiraMetaTag(label: summary.hdrBadge!),
          ],
        ),
        if (metaParts.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            metaParts.join(' · '),
            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

  Widget _buildAudioRow(BuildContext context, FiraMediaStream s) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final detailParts = <String>[
      if (s.language != null && s.language!.trim().isNotEmpty)
        s.language!.trim().toUpperCase(),
      if (s.title != null && s.title!.trim().isNotEmpty) s.title!.trim(),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FiraMetaTag(
              label: s.codec.isEmpty ? 'AUDIO' : s.codec.toUpperCase(),
            ),
            if (s.channels != null && s.channels! > 0)
              FiraMetaTag(label: formatMediaChannels(s.channels!)),
            if (s.isDefault) const FiraMetaTag(label: 'DEFAULT'),
          ],
        ),
        if (detailParts.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            detailParts.join(' · '),
            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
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
            if (i > 0)
              Divider(height: FiraSpacing.lg, color: colors.hairlineBorder),
            _buildSubtitleStreamRow(
              context,
              l10n,
              embeddedSubs[i],
              external: false,
            ),
          ],
          for (var i = 0; i < streamExternalSubs.length; i++) ...[
            if (embeddedSubs.isNotEmpty || i > 0)
              Divider(height: FiraSpacing.lg, color: colors.hairlineBorder),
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
              Divider(height: FiraSpacing.lg, color: colors.hairlineBorder),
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
    final detailParts = <String>[
      if (s.language != null && s.language!.trim().isNotEmpty)
        s.language!.trim().toUpperCase(),
      if (s.title != null && s.title!.trim().isNotEmpty) s.title!.trim(),
      if (s.isDefault) 'DEFAULT',
      if (s.isForced) 'FORCED',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FiraMetaTag(
              label: external
                  ? l10n.mediaInfoExternalBadge
                  : l10n.mediaInfoEmbeddedBadge,
              tone: external ? FiraMetaTagTone.accent : FiraMetaTagTone.neutral,
            ),
            FiraMetaTag(label: s.codec.isEmpty ? 'SUB' : s.codec.toUpperCase()),
          ],
        ),
        if (detailParts.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            detailParts.join(' · '),
            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.xs + 2,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FiraMetaTag(
              label: l10n.mediaInfoExternalBadge,
              tone: FiraMetaTagTone.accent,
            ),
            if (sub.format.trim().isNotEmpty)
              FiraMetaTag(label: sub.format.trim().toUpperCase()),
            if (sub.language != null && sub.language!.trim().isNotEmpty)
              FiraMetaTag(label: sub.language!.trim().toUpperCase()),
          ],
        ),
        if (sub.title.trim().isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            sub.title,
            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

  Widget _buildSectionCard(
    BuildContext context, {
    Key? key,
    required String title,
    required List<Widget> children,
  }) {
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FiraSectionHeader(title: title),
        const SizedBox(height: FiraSpacing.sm),
        FiraSurfaceCard(
          padding: const EdgeInsets.all(FiraSpacing.md + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    );
  }
}
