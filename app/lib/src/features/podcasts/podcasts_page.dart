// Official Modular Plugin: Video Podcasts & RSS/OPML Feeds Hub Page.
// Default OFF, App Store SAFE, zero bundled copyrighted feeds.

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../plugins/plugin_l10n.dart';
import 'podcast_detail_page.dart';
import 'podcast_service.dart';

class PodcastsPage extends ConsumerStatefulWidget {
  const PodcastsPage({super.key, this.onPlayEpisode});

  /// Optional test hook for intercepting episode playback.
  final void Function(PodcastFeed feed, PodcastEpisode episode)? onPlayEpisode;

  @override
  ConsumerState<PodcastsPage> createState() => _PodcastsPageState();
}

class _PodcastsPageState extends ConsumerState<PodcastsPage> {
  bool _busy = false;

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _showAddFeedDialog() async {
    final feed = await showDialog<PodcastFeed>(
      context: context,
      builder: (_) => const _AddPodcastFeedDialog(),
    );
    if (feed != null && mounted) {
      _snack('${feed.title} (${feed.episodes.length})');
    }
  }

  Future<void> _importOpml() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['opml', 'xml'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final xml = await File(path).readAsString();
      final count = await ref
          .read(podcastStateProvider.notifier)
          .importOpml(xml);
      if (!mounted) return;
      _snack(
        pluginText(
          context,
          en: 'Imported $count feed(s) from OPML.',
          zhHans: '已从 OPML 导入 $count 个订阅源。',
          zhHant: '已從 OPML 匯入 $count 個訂閱源。',
          ja: 'OPML から $count 件のフィードをインポートしました。',
        ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportOpml() async {
    final opml = ref.read(podcastStateProvider.notifier).exportOpml();
    await Clipboard.setData(ClipboardData(text: opml));
    if (!mounted) return;
    _snack(
      pluginText(
        context,
        en: 'OPML 2.0 subscription XML copied to clipboard.',
        zhHans: 'OPML 2.0 订阅列表已复制到剪贴板。',
        zhHant: 'OPML 2.0 訂閱清單已複製到剪貼簿。',
        ja: 'OPML 2.0 XML をクリップボードにコピーしました。',
      ),
    );
  }

  Future<void> _refreshAll() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await ref.read(podcastStateProvider.notifier).refreshAllFeeds();
      if (!mounted) return;
      _snack(
        pluginText(
          context,
          en: 'Refreshed $ok feed(s).',
          zhHans: '已刷新 $ok 个订阅源。',
          zhHant: '已重新整理 $ok 個訂閱源。',
          ja: '$ok 件のフィードを更新しました。',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final state = ref.watch(podcastStateProvider);
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      key: const Key('podcasts_page'),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
              child: FiraPageHeader(
                leading: canPop
                    ? IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded),
                      )
                    : null,
                title: pluginText(
                  context,
                  en: 'Video Podcasts & RSS',
                  zhHans: '视频播客与 RSS',
                  zhHant: '影片播客與 RSS',
                  ja: 'ビデオポッドキャスト & RSS',
                ),
                actions: [
                  FilledButton.icon(
                    key: const Key('podcast_add_btn'),
                    onPressed: _busy ? null : _showAddFeedDialog,
                    icon: const Icon(Icons.rss_feed_rounded, size: 17),
                    label: Text(
                      pluginText(
                        context,
                        en: 'Add Feed',
                        zhHans: '添加订阅',
                        zhHant: '新增訂閱',
                        ja: 'フィード追加',
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    key: const Key('podcast_more_menu'),
                    enabled: !_busy,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                    onSelected: (v) {
                      if (v == 'import_opml') unawaited(_importOpml());
                      if (v == 'export_opml') unawaited(_exportOpml());
                      if (v == 'refresh_all') unawaited(_refreshAll());
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'import_opml',
                        child: Text(
                          pluginText(
                            context,
                            en: 'Import OPML 2.0',
                            zhHans: '导入 OPML 2.0',
                            zhHant: '匯入 OPML 2.0',
                            ja: 'OPML 2.0 をインポート',
                          ),
                        ),
                      ),
                      if (state.feeds.isNotEmpty)
                        PopupMenuItem(
                          value: 'export_opml',
                          child: Text(
                            pluginText(
                              context,
                              en: 'Copy OPML 2.0 Export',
                              zhHans: '复制 OPML 2.0 导出',
                              zhHant: '複製 OPML 2.0 匯出',
                              ja: 'OPML 2.0 をコピー',
                            ),
                          ),
                        ),
                      if (state.feeds.isNotEmpty)
                        PopupMenuItem(
                          value: 'refresh_all',
                          child: Text(
                            pluginText(
                              context,
                              en: 'Refresh All Feeds',
                              zhHans: '刷新全部订阅',
                              zhHant: '重新整理全部訂閱',
                              ja: 'すべて更新',
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (_busy || state.refreshingFeedIds.isNotEmpty)
              const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: state.feeds.isEmpty
                  ? Center(
                      child: Padding(
                        padding: EdgeInsets.all(gutter),
                        child: FiraEmptyState(
                          pose: FiraMascotPose.thinking,
                          title: pluginText(
                            context,
                            en: 'No Podcast or RSS Feeds Yet',
                            zhHans: '尚未订阅任何视频播客或 RSS 源',
                            zhHant: '尚未訂閱任何影片播客或 RSS 源',
                            ja: '購読中のポッドキャスト / RSS はありません',
                          ),
                          body: pluginText(
                            context,
                            en: 'Add your own RSS 2.0, Atom, or MediaRSS feed URL, or import an OPML 2.0 subscription file.',
                            zhHans: '添加任意 RSS 2.0 / Atom / MediaRSS 订阅链接，或导入 OPML 2.0 订阅文件即可直接播放。',
                            zhHant: '新增任意 RSS 2.0 / Atom / MediaRSS 訂閱連結，或匯入 OPML 2.0 訂閱檔即可直接播放。',
                            ja: 'RSS 2.0 / Atom / MediaRSS URL の追加、または OPML 2.0 ファイルのインポートで視聴できます。',
                          ),
                          mascotSize: 112,
                          primaryAction: FilledButton.icon(
                            onPressed: _busy ? null : _showAddFeedDialog,
                            icon: const Icon(Icons.add_rounded),
                            label: Text(
                              pluginText(
                                context,
                                en: 'Add RSS Feed',
                                zhHans: '添加 RSS 订阅',
                                zhHant: '新增 RSS 訂閱',
                                ja: 'RSS フィードを追加',
                              ),
                            ),
                          ),
                          secondaryAction: OutlinedButton.icon(
                            onPressed: _busy ? null : _importOpml,
                            icon: const Icon(Icons.upload_file_rounded),
                            label: Text(
                              pluginText(
                                context,
                                en: 'Import OPML',
                                zhHans: '导入 OPML',
                                zhHant: '匯入 OPML',
                                ja: 'OPML をインポート',
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        gutter,
                        FiraSpacing.sm,
                        gutter,
                        FiraAdaptiveInfo.of(
                          context,
                        ).shellBottomClearanceFor(context),
                      ),
                      itemCount: state.feeds.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: FiraSpacing.sm),
                      itemBuilder: (ctx, idx) {
                        final feed = state.feeds[idx];
                        final videoCount =
                            feed.episodes.where((e) => e.isVideo).length;
                        return RepaintBoundary(
                          child: FiraSurfaceCard(
                            key: Key('podcast_feed_card_${feed.id}'),
                            padding: const EdgeInsets.all(FiraSpacing.md),
                            onTap: () => Navigator.of(context).push(
                              FiraCinemaPageRoute<void>(
                                builder: (_) => PodcastDetailPage(
                                  feedId: feed.id,
                                  onPlayEpisode: widget.onPlayEpisode,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 56,
                                  height: 56,
                                  decoration: BoxDecoration(
                                    color: colors.surfaceElevated,
                                    borderRadius: BorderRadius.circular(
                                      FiraRadius.sm,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: feed.artworkUrl.isNotEmpty
                                      ? Image.network(
                                          feed.artworkUrl,
                                          fit: BoxFit.cover,
                                          cacheWidth: 168,
                                          gaplessPlayback: true,
                                          filterQuality: FilterQuality.low,
                                          errorBuilder: (_, _, _) => Icon(
                                            Icons.podcasts_rounded,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        )
                                      : Icon(
                                          Icons.podcasts_rounded,
                                          color: colors.onSurfaceVariant,
                                        ),
                                ),
                              const SizedBox(width: FiraSpacing.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      feed.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      feed.description.isNotEmpty
                                          ? feed.description
                                          : feed.feedUrl,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                    const SizedBox(height: FiraSpacing.xs),
                                    Wrap(
                                      spacing: FiraSpacing.xs,
                                      children: [
                                        FiraMetaTag(
                                          label:
                                              '${feed.episodes.length} ${pluginText(context, en: "episodes", zhHans: "集", zhHant: "集", ja: "話")}',
                                        ),
                                        if (videoCount > 0)
                                          FiraMetaTag(label: 'VIDEO $videoCount'),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: pluginText(
                                  context,
                                  en: 'Refresh',
                                  zhHans: '刷新',
                                  zhHant: '重新整理',
                                  ja: '更新',
                                ),
                                onPressed: () => unawaited(
                                  ref
                                      .read(podcastStateProvider.notifier)
                                      .refreshFeed(feed.id)
                                      .catchError((e) {
                                        _snack('$e');
                                        return null;
                                      }),
                                ),
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ],
                          ),
                        ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddPodcastFeedDialog extends ConsumerStatefulWidget {
  const _AddPodcastFeedDialog();

  @override
  ConsumerState<_AddPodcastFeedDialog> createState() =>
      _AddPodcastFeedDialogState();
}

class _AddPodcastFeedDialogState extends ConsumerState<_AddPodcastFeedDialog> {
  final TextEditingController _urlCtrl = TextEditingController();
  bool _allowLan = false;
  bool _submitting = false;
  String? _errorText;

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final feed = await ref
          .read(podcastStateProvider.notifier)
          .subscribeUrl(raw, allowLan: _allowLan);
      if (mounted) Navigator.of(context).pop(feed);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _errorText = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('podcast_add_feed_dialog'),
      title: Text(
        pluginText(
          context,
          en: 'Add RSS / Atom Video Feed',
          zhHans: '添加 RSS / Atom 视频订阅源',
          zhHant: '新增 RSS / Atom 影片訂閱源',
          ja: 'RSS / Atom フィードを追加',
        ),
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              pluginText(
                context,
                en: 'Subscribe to any RSS 2.0, Atom, or MediaRSS podcast feed. FirePlayer ships with zero bundled feeds.',
                zhHans: '支持标准 RSS 2.0、Atom 与 MediaRSS 视频/音频播客。本应用不内置任何第三方订阅源。',
                zhHant: '支援標準 RSS 2.0、Atom 與 MediaRSS 影片/音訊播客。本應用不內建任何第三方訂閱源。',
                ja: 'RSS 2.0 / Atom / MediaRSS フィードに対応。バンドル済みフィードは含まれません。',
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.firaColors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
            TextField(
              key: const Key('podcast_feed_url_input'),
              controller: _urlCtrl,
              autofocus: true,
              enabled: !_submitting,
              decoration: const InputDecoration(
                labelText: 'Feed URL (https://...)',
                hintText: 'https://example.org/feed.xml',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            SwitchListTile(
              key: const Key('podcast_allow_lan_switch'),
              contentPadding: EdgeInsets.zero,
              value: _allowLan,
              onChanged: _submitting
                  ? null
                  : (v) => setState(() => _allowLan = v),
              title: Text(
                pluginText(
                  context,
                  en: 'Allow Self-Hosted LAN Feed',
                  zhHans: '允许局域网自建订阅源',
                  zhHant: '允許區域網路自建訂閱源',
                  ja: 'LAN 内のセルフホストフィードを許可',
                ),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: FiraSpacing.xs),
              Text(
                _errorText!,
                style: TextStyle(color: context.firaColors.danger, fontSize: 12.5),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context).connectCancel),
        ),
        FilledButton(
          key: const Key('podcast_add_feed_submit_btn'),
          onPressed: _submitting ? null : () => unawaited(_submit()),
          child: Text(AppLocalizations.of(context).connectAdd),
        ),
      ],
    );
  }
}
