// Helper widgets & modals for CommunitySourceBrowserPage:
// - Persistent "Community · Unofficial" trust banner
// - Per-source selector pill with trust badge
// - Responsive VOD poster card
// - Add Community Source sheet (Feed URL / Subscription URL / Paste JSON / QR)
// - Multi-route Episode Detail sheet

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';
import 'community_source_disclaimer_dialog.dart';
import 'community_source_service.dart';
import 'community_vod_feed_parser.dart';
import 'plugin_l10n.dart';

/// Maps raw exceptions from [CommunitySourceService] / network layers to clean,
/// localized user-facing messages (never exposing raw Dart exception dumps).
String sanitizeCommunitySourceError(BuildContext context, Object error) {
  if (error is CommunitySourceException) {
    // TODO(l10n-051): migrate communityErr* messages to ARB
    return switch (error.code) {
      CommunitySourceErrorCode.ssrfBlocked => pluginText(
        context,
        en: 'Blocked unsafe or private-network URL by security policy.',
        zhHans: '安全策略已拦截不安全或内网地址。',
        zhHant: '安全策略已攔截不安全或內網位址。',
        ja: 'セキュリティポリシーにより安全でない、またはプライベートネットワークの URL をブロックしました。',
      ),
      CommunitySourceErrorCode.invalidUrl => pluginText(
        context,
        en: 'Invalid URL format. Please enter a valid http/https address.',
        zhHans: '链接格式无效，请输入合法的 http/https 地址。',
        zhHant: '連結格式無效，請輸入合法的 http/https 位址。',
        ja: 'URL 形式が無効です。正しい http/https アドレスを入力してください。',
      ),
      CommunitySourceErrorCode.timeout => pluginText(
        context,
        en: 'Connection timed out. Please try again later.',
        zhHans: '连接超时，请稍后重试。',
        zhHant: '連線逾時，請稍後重試。',
        ja: '接続がタイムアウトしました。しばらくしてから再試行してください。',
      ),
      CommunitySourceErrorCode.responseTooLarge => pluginText(
        context,
        en: 'Remote feed response exceeded the 4 MiB safety limit.',
        zhHans: '远端源返回内容超出 4 MiB 安全上限。',
        zhHant: '遠端來源回傳內容超出 4 MiB 安全上限。',
        ja: 'リモートフィードの応答が 4 MiB の安全上限を超えました。',
      ),
      CommunitySourceErrorCode.redirectLimitExceeded => pluginText(
        context,
        en: 'Too many HTTP redirects from remote source.',
        zhHans: '远端源重定向次数过多。',
        zhHant: '遠端來源重新導向次數過多。',
        ja: 'リモートソースのリダイレクト回数が多すぎます。',
      ),
      CommunitySourceErrorCode.parseError => pluginText(
        context,
        en: 'Unable to parse feed or manifest format.',
        zhHans: '无法解析该点播源或订阅清单格式。',
        zhHant: '無法解析此隨選來源或訂閱清單格式。',
        ja: 'フィードまたはマニフェスト形式を解析できませんでした。',
      ),
      CommunitySourceErrorCode.disclaimerRequired => pluginText(
        context,
        en: 'Please review and accept the disclaimer first.',
        zhHans: '请先阅读并同意免责声明。',
        zhHant: '請先閱讀並同意免責聲明。',
        ja: '最初に免責事項を確認して同意してください。',
      ),
      CommunitySourceErrorCode.unavailable => pluginText(
        context,
        en: 'Community Source Bridge is currently unavailable or disabled.',
        zhHans: '通用社区源桥接当前不可用或已停用。',
        zhHant: '通用社群來源橋接目前無法使用或已停用。',
        ja: 'コミュニティソースブリッジは現在利用できないか無効になっています。',
      ),
      CommunitySourceErrorCode.httpError => pluginText(
        context,
        en: 'Unable to reach the remote community source.',
        zhHans: '无法连接远端社区源，请检查网络或地址。',
        zhHant: '無法連線至遠端社群來源，請檢查網路或位址。',
        ja: 'リモートコミュニティソースに接続できませんでした。',
      ),
    };
  }
  return pluginText(
    context,
    en: 'Operation failed. Please check the source and try again.',
    zhHans: '操作失败，请检查社区源配置后重试。',
    zhHant: '操作失敗，請檢查社群來源設定後重試。',
    ja: '操作に失敗しました。ソースを確認して再試行してください。',
  );
}

/// Bounded in-memory LRU cache for SSRF-hardened community poster bytes.
final LinkedHashMap<String, Uint8List> _communityPosterCache =
    LinkedHashMap<String, Uint8List>();
const int _kMaxCachedCommunityPosters = 64;
const int _kMaxCommunityPosterBytes = 2 * 1024 * 1024;

/// Renders a community poster exclusively through [CommunityHardenedHttpClient]
/// (SSRF DNS check, IP pinning, per-hop redirect guard, streaming cap, zero
/// cookies/credentials) — NEVER raw `Image.network`.
class CommunityHardenedPosterImage extends StatefulWidget {
  const CommunityHardenedPosterImage({
    super.key,
    required this.url,
    required this.httpClient,
    required this.placeholder,
  });

  final String url;
  final CommunityHardenedHttpClient httpClient;
  final Widget placeholder;

  @override
  State<CommunityHardenedPosterImage> createState() =>
      _CommunityHardenedPosterImageState();
}

class _CommunityHardenedPosterImageState
    extends State<CommunityHardenedPosterImage> {
  Uint8List? _bytes;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CommunityHardenedPosterImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.httpClient != widget.httpClient) {
      _bytes = null;
      _load();
    }
  }

  void _load() {
    final url = widget.url.trim();
    if (!CommunityVodFeedParser.isSafePublicHttpUrl(url)) {
      _bytes = null;
      return;
    }
    final cached = _communityPosterCache.remove(url);
    if (cached != null) {
      _communityPosterCache[url] = cached;
      _bytes = cached;
      return;
    }
    final gen = ++_loadGen;
    unawaited(
      widget.httpClient
          .getBytes(url, maxBytes: _kMaxCommunityPosterBytes)
          .then((data) {
            if (data.isEmpty) return;
            _communityPosterCache[url] = data;
            while (_communityPosterCache.length > _kMaxCachedCommunityPosters) {
              _communityPosterCache.remove(_communityPosterCache.keys.first);
            }
            if (mounted && gen == _loadGen) {
              setState(() => _bytes = data);
            }
          })
          .catchError((Object _) {
            // SSRF-blocked or network errors silently fall back to placeholder.
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _bytes;
    if (data == null || data.isEmpty) return widget.placeholder;
    return Image.memory(
      data,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => widget.placeholder,
    );
  }
}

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
          Text(
            Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityUnofficialBannerBody ??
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
                itemBuilder: (ctx) {
                  final l10n = Localizations.of<AppLocalizations>(ctx, AppLocalizations);
                  return [
                    PopupMenuItem<String>(
                      value: 'toggle',
                      child: Text(
                        source.enabled
                            ? (l10n?.communityToggleSourceDisable ??
                                  pluginText(ctx, en: 'Disable Source', zhHans: '停用该源', zhHant: '停用此來源', ja: 'ソースを無効化'))
                            : (l10n?.communityToggleSourceEnable ??
                                  pluginText(ctx, en: 'Enable Source', zhHans: '启用该源', zhHant: '啟用此來源', ja: 'ソースを有効化')),
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'remove',
                      child: Text(
                        l10n?.communityRemoveSourceMenu ??
                            pluginText(ctx, en: 'Remove Source', zhHans: '删除该源', zhHant: '移除此來源', ja: 'ソースを削除'),
                      ),
                    ),
                  ];
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Poster card used inside the responsive VOD browse/search grid.
///
/// Wrapped in [TvFocusableCard] for TV D-Pad & keyboard accessibility and loads
/// community posters exclusively through [CommunityHardenedPosterImage].
class CommunityVodPosterCard extends StatelessWidget {
  const CommunityVodPosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.httpClient,
  });

  final CommunityVodItem item;
  final VoidCallback onTap;
  final CommunityHardenedHttpClient? httpClient;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final placeholder = Center(
      child: Icon(
        Icons.movie_outlined,
        size: 36,
        color: colors.onSurfaceVariant,
      ),
    );
    final posterUrl = item.posterUrl;
    final hasSafePoster =
        posterUrl != null &&
        httpClient != null &&
        CommunityVodFeedParser.isSafePublicHttpUrl(posterUrl);

    return TvFocusableCard(
      borderRadius: FiraRadius.card,
      focusedScale: 1.04,
      semanticLabel: item.title,
      onActivate: onTap,
      child: FiraSurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(color: colors.surfaceVariant),
                    child: hasSafePoster
                        ? CommunityHardenedPosterImage(
                            url: posterUrl,
                            httpClient: httpClient!,
                            placeholder: placeholder,
                          )
                        : placeholder,
                  ),
                  if (item.remarks != null)
                    Positioned(
                      top: FiraSpacing.xs,
                      left: FiraSpacing.xs,
                      right: FiraSpacing.xs,
                      child: Align(
                        alignment: Alignment.topRight,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.xs + 2,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: FiraPalette.darkBackground.withValues(
                              alpha: 0.82,
                            ),
                            borderRadius: BorderRadius.circular(FiraRadius.tag),
                          ),
                          child: Text(
                            item.remarks!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall?.copyWith(
                              color: FiraPalette.darkOnSurface,
                              fontWeight: FontWeight.w600,
                            ),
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
        _error = sanitizeCommunitySourceError(context, e);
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
        _error = sanitizeCommunitySourceError(context, e);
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
                label: Text(
                  Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityImportTabFeedUrl ??
                      pluginText(context, en: 'Feed URL', zhHans: '点播源 URL', zhHant: '隨選來源 URL', ja: 'フィード URL'),
                ),
              ),
              ButtonSegment<_AddSourceMode>(
                value: _AddSourceMode.subscriptionUrl,
                label: Text(
                  Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityImportTabSubUrl ??
                      pluginText(context, en: 'Subscription', zhHans: '订阅链接', zhHant: '訂閱連結', ja: '購読 URL'),
                ),
              ),
              ButtonSegment<_AddSourceMode>(
                value: _AddSourceMode.pasteJson,
                label: Text(
                  Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityImportTabPasteJson ??
                      pluginText(context, en: 'Paste JSON', zhHans: '粘贴 JSON', zhHant: '貼上 JSON', ja: 'JSON 貼付'),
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
                labelText:
                    Localizations.of<AppLocalizations>(context, AppLocalizations)?.communitySourceNameLabel ??
                    pluginText(context, en: 'Source Name', zhHans: '源名称', zhHant: '來源名稱', ja: 'ソース名'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('community_import_url_input'),
              controller: _urlCtrl,
              decoration: InputDecoration(
                // TODO(l10n-051): migrate communityApiUrlLabel to ARB
                labelText: pluginText(
                  context,
                  en: 'API URL (https://...)',
                  zhHans: '接口地址（https://...）',
                  zhHant: '介面網址（https://...）',
                  ja: 'API URL (https://...)',
                ),
                hintText: 'https://feed.example.invalid/api/vod/',
                border: const OutlineInputBorder(),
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
              decoration: InputDecoration(
                // TODO(l10n-051): migrate communitySubManifestUrlLabel to ARB
                labelText: pluginText(
                  context,
                  en: 'Subscription Manifest URL (https://...)',
                  zhHans: '订阅清单地址（https://...）',
                  zhHant: '訂閱清單網址（https://...）',
                  ja: '購読マニフェスト URL (https://...)',
                ),
                hintText: 'https://manifest.example.invalid/sources.json',
                border: const OutlineInputBorder(),
              ),
            ),
          ] else ...[
            TextField(
              key: const Key('community_import_json_input'),
              controller: _jsonCtrl,
              minLines: 4,
              maxLines: 8,
              decoration: InputDecoration(
                labelText:
                    Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityPasteJsonLabel ??
                    pluginText(context, en: 'Subscription Manifest JSON or Source JSON', zhHans: '订阅清单 JSON 或单源 JSON', zhHant: '訂閱清單 JSON 或單一來源 JSON', ja: '購読マニフェスト JSON または単一ソース JSON'),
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
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.onOpenQrImport != null)
                OutlinedButton.icon(
                  key: const Key('community_qr_import_btn'),
                  onPressed: _submitting
                      ? null
                      : () => unawaited(_handleQrImport()),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  label: Text(
                    Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityQrImportBtn ??
                        pluginText(context, en: 'QR / Phone Push', zhHans: '扫码 / 手机推送', zhHant: '掃碼 / 手機推送', ja: 'QR / スマホ送信'),
                  ),
                ),
              FilledButton(
                key: const Key('community_import_submit_btn'),
                onPressed: _submitting ? null : () => unawaited(_submit()),
                child: Text(
                  _submitting
                      ? '...'
                      : (Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityImportSubmitBtn ??
                            pluginText(context, en: 'Import', zhHans: '导入', zhHant: '匯入', ja: 'インポート')),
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
  static const int _kEpisodeChunkSize = 50;

  late CommunityVodItem _detail;
  bool _loading = false;
  bool _validatingPlay = false;
  String? _error;
  int _selectedRouteIndex = 0;
  int _selectedChunkIndex = 0;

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
        _error = sanitizeCommunitySourceError(context, e);
        _loading = false;
      });
    }
  }

  Future<void> _playEpisode(CommunityVodEpisode ep) async {
    if (_validatingPlay) return;
    setState(() {
      _validatingPlay = true;
      _error = null;
    });
    try {
      final validated = await widget.service.httpClient.ssrfGuard
          .validateUrlString(ep.url);
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onPlayStream?.call(
        title: '${_detail.title} · ${ep.title}',
        url: validated.toString(),
        sourceName: widget.source.name,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = sanitizeCommunitySourceError(context, e);
        _validatingPlay = false;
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
    final allEpisodes = activeRoute?.episodes ?? const <CommunityVodEpisode>[];
    final chunkCount = allEpisodes.isEmpty
        ? 0
        : (allEpisodes.length + _kEpisodeChunkSize - 1) ~/ _kEpisodeChunkSize;
    final safeChunkIdx = chunkCount == 0
        ? 0
        : _selectedChunkIndex.clamp(0, chunkCount - 1);
    final chunkStart = safeChunkIdx * _kEpisodeChunkSize;
    final chunkEnd = (chunkStart + _kEpisodeChunkSize)
        .clamp(0, allEpisodes.length);
    final visibleCount = chunkEnd - chunkStart;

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
          if (_loading || _validatingPlay)
            const LinearProgressIndicator(minHeight: 2),
          if (_error != null) ...[
            FiraSurfaceCard(
              isError: true,
              padding: const EdgeInsets.all(FiraSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _error!,
                      style: TextStyle(color: colors.danger, fontSize: 12.5),
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  OutlinedButton.icon(
                    key: const Key('community_detail_retry_btn'),
                    onPressed: _loading ? null : () => unawaited(_loadDetail()),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(
                      Localizations.of<AppLocalizations>(
                            context,
                            AppLocalizations,
                          )?.lanPushRetry ??
                          pluginText(
                            context,
                            en: 'Retry',
                            zhHans: '重试',
                            zhHant: '重試',
                            ja: '再試行',
                          ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
          ],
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
                    onSelected: (_) => setState(() {
                      _selectedRouteIndex = i;
                      _selectedChunkIndex = 0;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
          ],
          if (chunkCount > 1) ...[
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: chunkCount,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: FiraSpacing.xs),
                itemBuilder: (_, cIdx) {
                  final startNo = cIdx * _kEpisodeChunkSize + 1;
                  final endNo = ((cIdx + 1) * _kEpisodeChunkSize)
                      .clamp(startNo, allEpisodes.length);
                  return ChoiceChip(
                    key: Key('community_episode_chunk_$cIdx'),
                    label: Text('$startNo–$endNo'),
                    selected: cIdx == safeChunkIdx,
                    onSelected: (_) =>
                        setState(() => _selectedChunkIndex = cIdx),
                  );
                },
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
          ],
          if (visibleCount > 0)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: GridView.builder(
                key: const Key('community_episode_grid'),
                shrinkWrap: true,
                itemCount: visibleCount,
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 148,
                  mainAxisExtent: 44,
                  mainAxisSpacing: FiraSpacing.xs,
                  crossAxisSpacing: FiraSpacing.xs,
                ),
                itemBuilder: (ctx, relIdx) {
                  final epIdx = chunkStart + relIdx;
                  final ep = allEpisodes[epIdx];
                  return OutlinedButton(
                    key: Key('community_episode_btn_${safeRouteIdx}_$epIdx'),
                    onPressed: _validatingPlay
                        ? null
                        : () => unawaited(_playEpisode(ep)),
                    child: Text(
                      ep.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                },
              ),
            )
          else if (!_loading && _error == null)
            Text(
              Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityNoPlayableEpisodes ??
                  pluginText(context, en: 'No playable http/https episodes available for this item.', zhHans: '该条目暂无可用的 http/https 播放剧集。', zhHant: '此項目暫無可用的 http/https 播放劇集。', ja: '再生可能な http/https エピソードがありません。'),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
