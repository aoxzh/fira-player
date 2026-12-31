// Interactive `yt-download` (`yt-dlp`) panel embedded inside `DownloadsPage`
// when the optional `yt-download` official plugin is enabled.
//
// Features:
// - URL input + paste + format/subtitle probe (`ytDownloadProbe`)
// - Curated quality presets + expandable raw format table + subtitle multi-select
// - 1-click desktop managed binary install & settings sheet
// - Graceful mobile sandbox fallback with 1-tap "Open in Web Sniffer" handoff

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_yt_download_rpc_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../library/downloads_queue_widgets.dart';
import '../player/video_player_page.dart';
import 'downloads_l10n.dart';
import 'web_video_sniffer_session.dart';

class YtDownloadPanel extends ConsumerStatefulWidget {
  const YtDownloadPanel({
    super.key,
    required this.gutter,
    required this.onOpenConfig,
    required this.onFallbackToWebSniffer,
    this.bottomPadding = FiraSpacing.xxxl,
    this.initialUrl,
  });

  final double gutter;
  final double bottomPadding;
  final String? initialUrl;
  final VoidCallback onOpenConfig;
  final ValueChanged<String> onFallbackToWebSniffer;

  @override
  ConsumerState<YtDownloadPanel> createState() => _YtDownloadPanelState();
}

class _YtDownloadPanelState extends ConsumerState<YtDownloadPanel> {
  final TextEditingController _urlCtrl = TextEditingController();
  bool _probing = false;
  bool _enqueuing = false;
  bool _installing = false;
  bool _showAllFormats = false;
  FiraYtProbeInfo? _probe;
  String? _selectedPresetId;
  String? _selectedFormatId;
  final Set<String> _selectedSubs = <String>{};
  bool _embedSubtitles = true;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    final seed = widget.initialUrl?.trim() ?? '';
    if (seed.isNotEmpty) _urlCtrl.text = seed;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _pasteUrl() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim() ?? '';
    if (text.isNotEmpty && mounted) {
      setState(() => _urlCtrl.text = text);
    }
  }

  Future<void> _installBinary() async {
    if (_installing) return;
    setState(() {
      _installing = true;
      _errorMsg = null;
    });
    try {
      await ref.read(firaCoreProvider).ytDownloadInstallBinary();
      if (!mounted) return;
      ref.invalidate(ytDownloadStatusProvider);
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (e) {
      if (mounted) setState(() => _errorMsg = '$e');
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  Future<void> _probeUrl() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty || _probing) return;
    setState(() {
      _probing = true;
      _errorMsg = null;
      _probe = null;
      _selectedPresetId = null;
      _selectedFormatId = null;
      _selectedSubs.clear();
      _showAllFormats = false;
    });
    try {
      final info = await ref.read(firaCoreProvider).ytDownloadProbe(url);
      if (!mounted) return;
      final status = ref.read(ytDownloadStatusProvider).asData?.value;
      setState(() {
        _probe = info;
        _embedSubtitles = status?.config.embedSubtitles ?? true;
        if (info.presets.isNotEmpty) {
          _selectedPresetId = info.presets.first.id;
        } else if (info.formats.isNotEmpty) {
          _selectedFormatId = info.formats.first.formatId;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _errorMsg = '$e');
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _enqueueSelected() async {
    final info = _probe;
    if (info == null || _enqueuing) return;
    final l = DownloadsL10n.of(context);
    final l10n = AppLocalizations.of(context);

    String selector = 'best';
    String qualityLabel = 'Auto';
    bool audioOnly = false;

    if (_selectedFormatId != null) {
      final fmt = info.formats
          .where((f) => f.formatId == _selectedFormatId)
          .firstOrNull;
      if (fmt != null) {
        selector = fmt.needsMerge && info.ffmpegAvailable
            ? '${fmt.formatId}+bestaudio/best'
            : fmt.formatId;
        qualityLabel = fmt.isAudioOnly
            ? '${fmt.ext.toUpperCase()} (${l.ytAudioOnlyTag})'
            : '${fmt.resolution} ${fmt.ext.toUpperCase()}';
        audioOnly = fmt.isAudioOnly;
      }
    } else if (_selectedPresetId != null) {
      final preset = info.presets
          .where((p) => p.id == _selectedPresetId)
          .firstOrNull;
      if (preset != null) {
        selector = preset.formatSelector;
        qualityLabel = preset.label;
        audioOnly = preset.audioOnly;
      }
    }

    setState(() {
      _enqueuing = true;
      _errorMsg = null;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .ytDownloadEnqueue(
            url: info.webpageUrl.isNotEmpty ? info.webpageUrl : info.url,
            title: info.title,
            uploader: info.uploader,
            thumbnailUrl: info.thumbnailUrl,
            formatSelector: selector,
            qualityLabel: qualityLabel,
            audioOnly: audioOnly,
            subtitleLangs: _selectedSubs.toList(growable: false),
            embedSubtitles: _embedSubtitles,
          );
      if (!mounted) return;
      ref.invalidate(ytDownloadTasksProvider);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      _snack(l.ytQueuedSnack);
    } catch (e) {
      final err = '$e';
      if (mounted) {
        setState(() {
          _errorMsg = err.toLowerCase().contains('wifi_only_metered')
              ? l10n.downloadsMeteredResumeBlocked
              : err;
        });
      }
    } finally {
      if (mounted) setState(() => _enqueuing = false);
    }
  }

  Future<void> _playTask(FiraYtDownloadTask task) async {
    final target = task.toPlaybackTarget();
    if (target == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(target: target)),
    );
  }

  String _formatActionError(Object error) {
    final err = '$error';
    if (err.toLowerCase().contains('wifi_only_metered')) {
      return AppLocalizations.of(context).downloadsMeteredResumeBlocked;
    }
    return err;
  }

  Future<void> _cancelTask(FiraYtDownloadTask task) async {
    try {
      await ref.read(firaCoreProvider).ytDownloadCancel(task.id);
      if (!mounted) return;
      ref.invalidate(ytDownloadTasksProvider);
    } catch (e) {
      if (!mounted) return;
      _snack(_formatActionError(e));
    }
  }

  Future<void> _retryTask(FiraYtDownloadTask task) async {
    try {
      await ref.read(firaCoreProvider).ytDownloadRetry(task.id);
      if (!mounted) return;
      ref.invalidate(ytDownloadTasksProvider);
    } catch (e) {
      if (!mounted) return;
      final msg = _formatActionError(e);
      setState(() => _errorMsg = msg);
      _snack(msg);
    }
  }

  Future<void> _removeTask(FiraYtDownloadTask task) async {
    try {
      await ref.read(firaCoreProvider).ytDownloadRemove(task.id);
      if (!mounted) return;
      ref.invalidate(ytDownloadTasksProvider);
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (e) {
      if (!mounted) return;
      _snack(_formatActionError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = DownloadsL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final statusAsync = ref.watch(ytDownloadStatusProvider);
    final tasks =
        ref.watch(ytDownloadTasksProvider).asData?.value ??
        const <FiraYtDownloadTask>[];

    return statusAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Padding(
        padding: EdgeInsets.symmetric(horizontal: widget.gutter),
        child: Center(
          child: Text('$e', style: TextStyle(color: colors.danger)),
        ),
      ),
      data: (status) {
        if (status.isAppStoreRestricted) {
          return ListView(
            padding: EdgeInsets.fromLTRB(
              widget.gutter,
              FiraSpacing.xs,
              widget.gutter,
              widget.bottomPadding,
            ),
            children: [
              FiraSurfaceCard(
                key: const Key('yt_download_app_store_card'),
                padding: const EdgeInsets.all(FiraSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.ytAppStoreRestrictedTitle,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    FilledButton.tonalIcon(
                      key: const Key('yt_download_fallback_sniffer_btn'),
                      onPressed: () =>
                          widget.onFallbackToWebSniffer(_urlCtrl.text.trim()),
                      icon: const Icon(Icons.radar_rounded, size: 18),
                      label: Text(l.ytSwitchToWebSnifferBtn),
                    ),
                  ],
                ),
              ),
            ],
          );
        }

        if (status.isMobileRestricted) {
          return ListView(
            padding: EdgeInsets.fromLTRB(
              widget.gutter,
              FiraSpacing.xs,
              widget.gutter,
              widget.bottomPadding,
            ),
            children: [
              FiraSurfaceCard(
                key: const Key('yt_download_mobile_fallback_card'),
                padding: const EdgeInsets.all(FiraSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.phonelink_lock_rounded,
                          color: colors.warning,
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Expanded(
                          child: Text(
                            l.ytMobileFallbackTitle,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      l.ytMobileFallbackDesc,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.md),
                    TextField(
                      key: const Key('yt_download_url_field'),
                      controller: _urlCtrl,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        hintText: l.ytUrlHint,
                        border: const OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: IconButton(
                          tooltip: l.paste,
                          onPressed: _pasteUrl,
                          icon: const Icon(Icons.content_paste_rounded, size: 18),
                        ),
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    FilledButton.icon(
                      key: const Key('yt_download_fallback_sniffer_btn'),
                      onPressed: () =>
                          widget.onFallbackToWebSniffer(_urlCtrl.text.trim()),
                      icon: const Icon(Icons.radar_rounded, size: 18),
                      label: Text(l.ytSwitchToWebSnifferBtn),
                    ),
                  ],
                ),
              ),
            ],
          );
        }

        return ListView(
          key: const Key('yt_download_panel_list'),
          padding: EdgeInsets.fromLTRB(
            widget.gutter,
            FiraSpacing.xs,
            widget.gutter,
            widget.bottomPadding,
          ),
          children: [
            if (!status.binaryFound) ...[
              FiraSurfaceCard(
                key: const Key('yt_download_binary_missing_card'),
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.terminal_rounded,
                          color: colors.warning,
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Expanded(
                          child: Text(
                            l.ytBinaryMissingTitle,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      l.ytBinaryMissingDesc,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        FilledButton.icon(
                          key: const Key('yt_download_install_binary_btn'),
                          onPressed: _installing ? null : _installBinary,
                          icon: _installing
                              ? const SizedBox.square(
                                  dimension: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.download_rounded, size: 17),
                          label: Text(
                            _installing
                                ? l.ytInstallingBinary
                                : l.ytInstallBinaryBtn,
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('yt_download_open_config_btn'),
                          onPressed: widget.onOpenConfig,
                          icon: const Icon(Icons.tune_rounded, size: 17),
                          label: Text(l.ytConfigureBtn),
                        ),
                        TextButton.icon(
                          onPressed: () => widget.onFallbackToWebSniffer(
                            _urlCtrl.text.trim(),
                          ),
                          icon: const Icon(Icons.radar_rounded, size: 17),
                          label: Text(l.ytSwitchToWebSnifferBtn),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ] else ...[
              FiraSurfaceCard(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FiraMetaTag(
                          label: 'yt-dlp ${status.binaryVersion ?? 'OK'}',
                          tone: FiraMetaTagTone.success,
                        ),
                        FiraMetaTag(
                          label: status.ffmpegAvailable
                              ? 'ffmpeg OK'
                              : 'ffmpeg missing',
                          tone: status.ffmpegAvailable
                              ? FiraMetaTagTone.success
                              : FiraMetaTagTone.neutral,
                        ),
                        TextButton.icon(
                          key: const Key('yt_download_open_config_btn'),
                          onPressed: widget.onOpenConfig,
                          icon: const Icon(Icons.tune_rounded, size: 16),
                          label: Text(l.ytConfigureBtn),
                        ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('yt_download_url_field'),
                            controller: _urlCtrl,
                            keyboardType: TextInputType.url,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => unawaited(_probeUrl()),
                            decoration: InputDecoration(
                              hintText: l.ytUrlHint,
                              border: const OutlineInputBorder(),
                              isDense: true,
                              prefixIcon: const Icon(
                                Icons.link_rounded,
                                size: 18,
                              ),
                              suffixIcon: IconButton(
                                tooltip: l.paste,
                                onPressed: _pasteUrl,
                                icon: const Icon(
                                  Icons.content_paste_rounded,
                                  size: 16,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: FiraSpacing.xs),
                        FilledButton.icon(
                          key: const Key('yt_download_probe_btn'),
                          onPressed: _probing ? null : _probeUrl,
                          icon: _probing
                              ? const SizedBox.square(
                                  dimension: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.search_rounded, size: 18),
                          label: Text(l.ytProbeBtn),
                        ),
                      ],
                    ),
                    if (_probing) ...[
                      const SizedBox(height: FiraSpacing.sm),
                      Text(
                        l.ytProbing,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ],
            if (_errorMsg != null) ...[
              FiraSurfaceCard(
                key: const Key('yt_download_error_card'),
                padding: const EdgeInsets.all(FiraSpacing.sm),
                child: Row(
                  children: [
                    Icon(Icons.error_outline_rounded, color: colors.danger),
                    const SizedBox(width: FiraSpacing.xs),
                    Expanded(
                      child: Text(
                        _errorMsg!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ],
            if (_probe != null) ...[
              _buildProbeCard(context, _probe!, l, colors, textTheme),
              const SizedBox(height: FiraSpacing.md),
            ],
            if (tasks.isNotEmpty) ...[
              FiraSectionHeader(title: l.ytRecentTasksTitle),
              const SizedBox(height: FiraSpacing.xs),
              for (final task in tasks) ...[
                YtDownloadTaskCard(
                  task: task,
                  onPlay: () => unawaited(_playTask(task)),
                  onCancel: () => unawaited(_cancelTask(task)),
                  onRetry: () => unawaited(_retryTask(task)),
                  onRemove: () => unawaited(_removeTask(task)),
                ),
                const SizedBox(height: FiraSpacing.sm),
              ],
            ],
          ],
        );
      },
    );
  }

  Widget _buildProbeCard(
    BuildContext context,
    FiraYtProbeInfo info,
    DownloadsL10n l,
    FiraColors colors,
    TextTheme textTheme,
  ) {
    final meta = <String>[
      if (info.uploader != null) info.uploader!,
      if (info.durationSec != null && info.durationSec! > 0)
        formatWebMediaDuration(info.durationSec!),
      if (info.extractor != null) info.extractor!,
    ];

    return FiraSurfaceCard(
      key: const Key('yt_download_probe_card'),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            info.title,
            style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              meta.join(' · '),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (!info.ffmpegAvailable) ...[
            const SizedBox(height: FiraSpacing.sm),
            Container(
              key: const Key('yt_download_ffmpeg_warn'),
              padding: const EdgeInsets.all(FiraSpacing.sm),
              decoration: BoxDecoration(
                color: colors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(FiraRadius.control),
                border: Border.all(
                  color: colors.warning.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                l.ytNeedsFfmpegWarn,
                style: textTheme.bodySmall?.copyWith(color: colors.warning),
              ),
            ),
          ],
          if (info.presets.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            Text(
              l.ytQuickPresets,
              style: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final p in info.presets)
                  ChoiceChip(
                    key: Key('yt_preset_${p.id}'),
                    label: Text(
                      p.estimatedBytes != null
                          ? '${p.label} · ${formatDownloadBytes(p.estimatedBytes!)}'
                          : p.label,
                    ),
                    selected:
                        _selectedFormatId == null && _selectedPresetId == p.id,
                    onSelected: (_) => setState(() {
                      _selectedPresetId = p.id;
                      _selectedFormatId = null;
                    }),
                  ),
              ],
            ),
          ],
          if (info.formats.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('yt_toggle_all_formats_btn'),
                onPressed: () =>
                    setState(() => _showAllFormats = !_showAllFormats),
                icon: Icon(
                  _showAllFormats
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                ),
                label: Text('${l.ytAllFormats} (${info.formats.length})'),
              ),
            ),
            if (_showAllFormats)
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final f in info.formats.take(24))
                    ChoiceChip(
                      key: Key('yt_format_${f.formatId}'),
                      label: Text(
                        [
                          f.isAudioOnly ? l.ytAudioOnlyTag : f.resolution,
                          f.ext.toUpperCase(),
                          if (f.filesizeBytes != null)
                            formatDownloadBytes(f.filesizeBytes!),
                        ].join(' · '),
                      ),
                      selected: _selectedFormatId == f.formatId,
                      onSelected: (_) => setState(() {
                        _selectedFormatId = f.formatId;
                      }),
                    ),
                ],
              ),
          ],
          if (info.subtitles.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            Text(
              l.ytSubtitlesHeader,
              style: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final s in info.subtitles.take(16))
                  FilterChip(
                    key: Key('yt_sub_${s.lang}'),
                    label: Text(s.isAuto ? '${s.name} (auto)' : s.name),
                    selected: _selectedSubs.contains(s.lang),
                    onSelected: (checked) => setState(() {
                      if (checked) {
                        _selectedSubs.add(s.lang);
                      } else {
                        _selectedSubs.remove(s.lang);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l.ytEmbedSubtitles,
                    style: textTheme.bodyMedium,
                  ),
                ),
                Switch(
                  key: const Key('yt_download_embed_subs_switch'),
                  value: _embedSubtitles,
                  onChanged: (v) => setState(() => _embedSubtitles = v),
                ),
              ],
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const Key('yt_download_enqueue_btn'),
              onPressed: _enqueuing ? null : _enqueueSelected,
              icon: _enqueuing
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download_for_offline_rounded, size: 18),
              label: Text(l.ytDownloadBtn),
            ),
          ),
        ],
      ),
    );
  }
}
