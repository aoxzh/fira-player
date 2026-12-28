// Helper widgets & modals for CommunitySourceBrowserPage:
// - Persistent "Community · Unofficial" trust banner
// - Per-source selector pill with trust badge
// - Responsive VOD poster card
// - Add Community Source sheet (Feed URL / Subscription URL / Paste JSON / QR)
// - Multi-route Episode Detail sheet

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'community_source_disclaimer_dialog.dart';
import 'community_source_service.dart';
import 'community_vod_feed_parser.dart';
import 'plugin_l10n.dart';

/// Callback invoked when the user selects an episode to play.
typedef CommunityPlayStreamCallback = void Function({
  required String title,
  required String url,
  required String sourceName,
});

/// Optional callback allowing integration with QR Phone Push (`lan_push`) to
/// capture an external manifest URL / JSON / `fira://` payload.
typedef CommunityQrImportCallback = Future<String?> Function(
  BuildContext context,
);

/// Persistent top banner clearly isolating third-party community sources.
class CommunityUnofficialBanner extends StatelessWidget {
  const CommunityUnofficialBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      key: const Key('community_unofficial_banner'),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.warning.withValues(alpha: isDark ? 0.12 : 0.09),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(
          color: colors.warning.withValues(alpha: isDark ? 0.34 : 0.28),
          width: 0.75,
        ),
      ),
      child: Wrap(
        spacing: FiraSpacing.sm,
        runSpacing: FiraSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const CommunityUnofficialBadge(),
          // TODO(l10n): communityUnofficialBannerBody
          Text(
            pluginText(
              context,
              en: 'User-supplied third-party feeds · Not affiliated with, verified, or hosted by FirePlayer.',
              zhHans: '用户自备第三方社区源 · 与 FirePlayer 无关，非官方审核或托管内容。',
              zhHant: '使用者自備第三方社群來源 · 與 FirePlayer 無關，非官方審核或託管內容。',
              ja: 'ユーザー提供のサードパーティソース · FirePlayer とは無関係であり、検証・ホストされていません。',
            ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// Selectable source pill displaying the persistent unofficial trust badge and
/// enable/remove controls.
class CommunitySourcePill extends StatelessWidget {
  const CommunitySourcePill({
    super.key,
    required this.source,
    required this.selected,
    required this.onTap,
    required this.onToggleEnabled,
    required this.onRemove,
  });

  final CommunitySourceDefinition source;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onToggleEnabled;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final borderColor = selected ? colors.accent : colors.hairlineBorder;
    return Material(
      color: selected ? colors.accentSoft : colors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        side: BorderSide(color: borderColor, width: selected ? 1.2 : 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(
            left: FiraSpacing.md,
            right: FiraSpacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                source.name,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: source.enabled
                      ? colors.onSurface
                      : colors.onSurfaceVariant,
                  decoration: source.enabled
                      ? null
                      : TextDecoration.lineThrough,
                ),
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
              const CommunityUnofficialBadge(compact: true),
              PopupMenuButton<String>(
                iconSize: 16,
                padding: EdgeInsets.zero,
                onSelected: (action) {
                  if (action == 'toggle') onToggleEnabled();
                  if (action == 'remove') onRemove();
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem<String>(
                    value: 'toggle',
                    // TODO(l10n): communityToggleSourceMenu
                    child: Text(
                      source.enabled
                          ? pluginText(
                              ctx,
                              en: 'Disable Source',
                              zhHans: '停用该源',
                              zhHant: '停用此來源',
                              ja: 'ソースを無効化',
                            )
                          : pluginText(
                              ctx,
                              en: 'Enable Source',
                              zhHans: '启用该源',
                              zhHant: '啟用此來源',
                              ja: 'ソースを有効化',
                            ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'remove',
                    // TODO(l10n): communityRemoveSourceMenu
                    child: Text(
                      pluginText(
                        ctx,
                        en: 'Remove Source',
                        zhHans: '删除该源',
                        zhHant: '移除此來源',
                        ja: 'ソースを削除',
                      ),
                    ),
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

/// Poster card used inside the responsive VOD browse/search grid.
class CommunityVodPosterCard extends StatelessWidget {
  const CommunityVodPosterCard({
    super.key,
    required this.item,
    required this.onTap,
  });

  final CommunityVodItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return FiraSurfaceCard(
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(color: colors.surfaceVariant),
                  child: item.posterUrl != null
                      ? Image.network(
                          item.posterUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.movie_outlined,
                            size: 36,
                            color: colors.onSurfaceVariant,
                          ),
                        )
                      : Icon(
                          Icons.movie_outlined,
                          size: 36,
                          color: colors.onSurfaceVariant,
                        ),
                ),
                if (item.remarks != null)
                  Positioned(
                    top: FiraSpacing.xs,
                    right: FiraSpacing.xs,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.xs + 2,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colors.scrim,
                        borderRadius: BorderRadius.circular(FiraRadius.tag),
                      ),
                      child: Text(
                        item.remarks!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onAccent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(FiraSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
                if (item.year != null || item.area != null) ...[
                  const SizedBox(height: FiraSpacing.xxs),
                  Text(
                    [?item.year, ?item.area].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _AddSourceMode { feedUrl, subscriptionUrl, pasteJson }

/// Modal sheet body for adding a Feed URL, Subscription Manifest URL, pasted
/// JSON payload, or optional QR Phone Push handoff.
class CommunityAddSourceSheet extends StatefulWidget {
  const CommunityAddSourceSheet({
    super.key,
    required this.service,
    required this.isKidsMode,
    this.onOpenQrImport,
  });

  final CommunitySourceService service;
  final bool isKidsMode;
  final CommunityQrImportCallback? onOpenQrImport;

  @override
  State<CommunityAddSourceSheet> createState() =>
      _CommunityAddSourceSheetState();
}

class _CommunityAddSourceSheetState extends State<CommunityAddSourceSheet> {
  _AddSourceMode _mode = _AddSourceMode.feedUrl;
  CommunitySourceFormat _format = CommunitySourceFormat.auto;
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _jsonCtrl = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _jsonCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final List<CommunitySourceDefinition> imported;
      switch (_mode) {
        case _AddSourceMode.feedUrl:
          final src = await widget.service.importSingleSource(
            name: _nameCtrl.text,
            apiUrl: _urlCtrl.text,
            format: _format,
            isKidsMode: widget.isKidsMode,
          );
          imported = [src];
        case _AddSourceMode.subscriptionUrl:
          imported = await widget.service.importManifestUrl(
            _urlCtrl.text,
            isKidsMode: widget.isKidsMode,
          );
        case _AddSourceMode.pasteJson:
          final res = await widget.service.importFromExternalPayload(
            _jsonCtrl.text,
            isKidsMode: widget.isKidsMode,
          );
          imported = res.importedSources;
      }
      if (!mounted) return;
      Navigator.of(context).pop(imported);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _submitting = false;
      });
    }
  }

  Future<void> _handleQrImport() async {
    final callback = widget.onOpenQrImport;
    if (callback == null || _submitting) return;
    final payload = await callback(context);
    if (payload == null || payload.trim().isEmpty || !mounted) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.service.importFromExternalPayload(
        payload,
        isKidsMode: widget.isKidsMode,
      );
      if (!mounted) return;
      Navigator.of(context).pop(result.importedSources);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CommunityUnofficialBanner(),
          const SizedBox(height: FiraSpacing.md),
          SegmentedButton<_AddSourceMode>(
            key: const Key('community_import_mode_segment'),
            segments: [
              ButtonSegment<_AddSourceMode>(
                value: _AddSourceMode.feedUrl,
                // TODO(l10n): communityImportTabFeedUrl
                label: Text(
                  pluginText(
                    context,
                    en: 'Feed URL',
                    zhHans: '点播源 URL',
                    zhHant: '隨選來源 URL',
                    ja: 'フィード URL',
                  ),
                ),
              ),
              ButtonSegment<_AddSourceMode>(
                value: _AddSourceMode.subscriptionUrl,
                // TODO(l10n): communityImportTabSubUrl
                label: Text(
                  pluginText(
                    context,
                    en: 'Subscription',
                    zhHans: '订阅链接',
                    zhHant: '訂閱連結',
                    ja: '購読 URL',
                  ),
                ),
              ),
              ButtonSegment<_AddSourceMode>(
                value: _AddSourceMode.pasteJson,
                // TODO(l10n): communityImportTabPasteJson
                label: Text(
                  pluginText(
                    context,
                    en: 'Paste JSON',
                    zhHans: '粘贴 JSON',
                    zhHant: '貼上 JSON',
                    ja: 'JSON 貼付',
                  ),
                ),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (sel) => setState(() {
              _mode = sel.first;
              _error = null;
            }),
          ),
          const SizedBox(height: FiraSpacing.md),
          if (_mode == _AddSourceMode.feedUrl) ...[
            TextField(
              key: const Key('community_import_name_input'),
              controller: _nameCtrl,
              decoration: InputDecoration(
                // TODO(l10n): communitySourceNameLabel
                labelText: pluginText(
                  context,
                  en: 'Source Name',
                  zhHans: '源名称',
                  zhHant: '來源名稱',
                  ja: 'ソース名',
                ),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('community_import_url_input'),
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'API URL (https://...)',
                hintText: 'https://feed.example.invalid/api/vod/',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            Wrap(
              spacing: FiraSpacing.xs,
              children: [
                for (final fmt in CommunitySourceFormat.values)
                  ChoiceChip(
                    label: Text(fmt.name.toUpperCase()),
                    selected: _format == fmt,
                    onSelected: (_) => setState(() => _format = fmt),
                  ),
              ],
            ),
          ] else if (_mode == _AddSourceMode.subscriptionUrl) ...[
            TextField(
              key: const Key('community_import_sub_url_input'),
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'Subscription Manifest URL (https://...)',
                hintText: 'https://manifest.example.invalid/sources.json',
                border: OutlineInputBorder(),
              ),
            ),
          ] else ...[
            TextField(
              key: const Key('community_import_json_input'),
              controller: _jsonCtrl,
              minLines: 4,
              maxLines: 8,
              decoration: InputDecoration(
                // TODO(l10n): communityPasteJsonLabel
                labelText: pluginText(
                  context,
                  en: 'Subscription Manifest JSON or Source JSON',
                  zhHans: '订阅清单 JSON 或单源 JSON',
                  zhHant: '訂閱清單 JSON 或單一來源 JSON',
                  ja: '購読マニフェスト JSON または単一ソース JSON',
                ),
                border: const OutlineInputBorder(),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Text(
              _error!,
              style: TextStyle(color: colors.danger, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Row(
            children: [
              if (widget.onOpenQrImport != null)
                OutlinedButton.icon(
                  key: const Key('community_qr_import_btn'),
                  onPressed: _submitting
                      ? null
                      : () => unawaited(_handleQrImport()),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  // TODO(l10n): communityQrImportBtn
                  label: Text(
                    pluginText(
                      context,
                      en: 'QR / Phone Push',
                      zhHans: '扫码 / 手机推送',
                      zhHant: '掃碼 / 手機推送',
                      ja: 'QR / スマホ送信',
                    ),
                  ),
                ),
              const Spacer(),
              FilledButton(
                key: const Key('community_import_submit_btn'),
                onPressed: _submitting ? null : () => unawaited(_submit()),
                // TODO(l10n): communityImportSubmitBtn
                child: Text(
                  _submitting
                      ? '...'
                      : pluginText(
                          context,
                          en: 'Import',
                          zhHans: '导入',
                          zhHant: '匯入',
                          ja: 'インポート',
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

/// Episode and multi-route detail sheet for a community VOD item.
class CommunityItemDetailSheet extends StatefulWidget {
  const CommunityItemDetailSheet({
    super.key,
    required this.item,
    required this.source,
    required this.service,
    required this.isKidsMode,
    this.onPlayStream,
  });

  final CommunityVodItem item;
  final CommunitySourceDefinition source;
  final CommunitySourceService service;
  final bool isKidsMode;
  final CommunityPlayStreamCallback? onPlayStream;

  @override
  State<CommunityItemDetailSheet> createState() =>
      _CommunityItemDetailSheetState();
}

class _CommunityItemDetailSheetState extends State<CommunityItemDetailSheet> {
  late CommunityVodItem _detail;
  bool _loading = false;
  String? _error;
  int _selectedRouteIndex = 0;

  @override
  void initState() {
    super.initState();
    _detail = widget.item;
    if (!_detail.hasPlayableRoutes) {
      unawaited(_loadDetail());
    }
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched = await widget.service.fetchDetail(
        widget.source,
        vodId: widget.item.id,
        isKidsMode: widget.isKidsMode,
      );
      if (!mounted) return;
      setState(() {
        if (fetched != null) _detail = fetched;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final routes = _detail.routes;
    final safeRouteIdx = routes.isEmpty
        ? 0
        : _selectedRouteIndex.clamp(0, routes.length - 1);
    final activeRoute = routes.isNotEmpty ? routes[safeRouteIdx] : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const CommunityUnofficialBadge(compact: true),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: Text(
                  [?_detail.year, ?_detail.area, ?_detail.remarks].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (_detail.description != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Text(
              _detail.description!,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: colors.danger, fontSize: 12.5),
            ),
          if (routes.length > 1) ...[
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (var i = 0; i < routes.length; i++)
                  ChoiceChip(
                    key: Key('community_route_chip_$i'),
                    label: Text(routes[i].name),
                    selected: i == safeRouteIdx,
                    onSelected: (_) => setState(() => _selectedRouteIndex = i),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
          ],
          if (activeRoute != null && activeRoute.episodes.isNotEmpty)
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (var i = 0; i < activeRoute.episodes.length; i++)
                  OutlinedButton(
                    key: Key('community_episode_btn_${safeRouteIdx}_$i'),
                    onPressed: () {
                      final ep = activeRoute.episodes[i];
                      Navigator.of(context).pop();
                      widget.onPlayStream?.call(
                        title: '${_detail.title} · ${ep.title}',
                        url: ep.url,
                        sourceName: widget.source.name,
                      );
                    },
                    child: Text(activeRoute.episodes[i].title),
                  ),
              ],
            )
          else if (!_loading)
            // TODO(l10n): communityNoPlayableEpisodes
            Text(
              pluginText(
                context,
                en: 'No playable http/https episodes available for this item.',
                zhHans: '该条目暂无可用的 http/https 播放剧集。',
                zhHant: '此項目暫無可用的 http/https 播放劇集。',
                ja: '再生可能な http/https エピソードがありません。',
              ),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
