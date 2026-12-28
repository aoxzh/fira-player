// Community Source Bridge browser page — strictly neutral, default-OFF,
// App Store-hidden, Kids Mode-blocked VOD feed & subscription adapter UI.
//
// Design & Compliance invariants:
// - Uses FiraPageHeader inside SafeArea (no legacy material app bar).
// - Uses tokens.dart exclusively via context.firaColors.
// - Persistent "Community · Unofficial" trust banner + per-source badge.
// - Gates access behind mandatory informed-consent disclaimer dialog.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart' show activeFamilyProfileProvider;
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_mascot.dart';
import 'community_source_browser_widgets.dart';
import 'community_source_disclaimer_dialog.dart';
import 'community_source_service.dart';
import 'community_vod_feed_parser.dart';
import 'plugin_l10n.dart';

export 'community_source_browser_widgets.dart'
    show CommunityPlayStreamCallback, CommunityQrImportCallback;

/// Browse, search, import, and play user-supplied third-party community VOD
/// feeds with unmistakable unofficial trust isolation.
///
/// Automatically watches [activeFamilyProfileProvider] and
/// [communitySourceServiceProvider] when mounted inside a [ProviderScope],
/// while remaining standalone-testable with explicit [service]/[isKidsMode].
class CommunitySourceBrowserPage extends StatelessWidget {
  const CommunitySourceBrowserPage({
    super.key,
    this.service,
    this.isKidsMode = false,
    this.onPlayStream,
    this.onOpenQrImport,
  });

  final CommunitySourceService? service;
  final bool isKidsMode;
  final CommunityPlayStreamCallback? onPlayStream;
  final CommunityQrImportCallback? onOpenQrImport;

  @override
  Widget build(BuildContext context) {
    final hasScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
        null;
    if (!hasScope) {
      return _CommunitySourceBrowserPageInner(
        service: service ?? CommunitySourceService(),
        isKidsMode: isKidsMode,
        onPlayStream: onPlayStream,
        onOpenQrImport: onOpenQrImport,
      );
    }
    return Consumer(
      builder: (ctx, ref, _) {
        final CommunitySourceService effectiveService =
            service ?? ref.watch(communitySourceServiceProvider);
        final liveKids =
            ref.watch(activeFamilyProfileProvider).asData?.value.isKids ??
            false;
        return _CommunitySourceBrowserPageInner(
          service: effectiveService,
          isKidsMode: isKidsMode || liveKids,
          onPlayStream: onPlayStream,
          onOpenQrImport: onOpenQrImport,
        );
      },
    );
  }
}

class _CommunitySourceBrowserPageInner extends StatefulWidget {
  const _CommunitySourceBrowserPageInner({
    required this.service,
    required this.isKidsMode,
    this.onPlayStream,
    this.onOpenQrImport,
  });

  final CommunitySourceService service;
  final bool isKidsMode;
  final CommunityPlayStreamCallback? onPlayStream;
  final CommunityQrImportCallback? onOpenQrImport;

  @override
  State<_CommunitySourceBrowserPageInner> createState() =>
      _CommunitySourceBrowserPageState();
}

class _CommunitySourceBrowserPageState
    extends State<_CommunitySourceBrowserPageInner> {
  late CommunitySourceService _service;
  final TextEditingController _searchCtrl = TextEditingController();

  bool _initializing = true;
  bool _disclaimerAccepted = false;
  bool _bridgeEnabled = false;
  bool _loadingFeed = false;
  String? _error;
  int _feedGen = 0;

  List<CommunitySourceDefinition> _sources = const [];
  String? _selectedSourceId;
  List<CommunityVodCategory> _categories = const [];
  String? _selectedCategoryId;
  CommunityVodPage? _page;
  String _activeKeyword = '';
  int _currentPageNumber = 1;

  @override
  void initState() {
    super.initState();
    _service = widget.service;
    unawaited(_hydrate());
  }

  @override
  void didUpdateWidget(covariant _CommunitySourceBrowserPageInner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service ||
        oldWidget.isKidsMode != widget.isKidsMode) {
      _feedGen++;
      _service = widget.service;
      _initializing = true;
      _loadingFeed = false;
      unawaited(_hydrate());
    }
  }

  @override
  void dispose() {
    _feedGen++;
    _searchCtrl.dispose();
    super.dispose();
  }

  bool get _isAvailable => _service.isAvailable(isKidsMode: widget.isKidsMode);

  CommunitySourceDefinition? get _selectedSource {
    if (_sources.isEmpty) return null;
    for (final s in _sources) {
      if (s.id == _selectedSourceId) return s;
    }
    for (final s in _sources) {
      if (s.enabled) return s;
    }
    return _sources.first;
  }

  Future<void> _hydrate() async {
    final gen = ++_feedGen;
    if (!_isAvailable) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _loadingFeed = false;
          _page = null;
          _categories = const [];
          _error = null;
        });
      }
      return;
    }
    final accepted = await _service.hasAcceptedDisclaimer();
    final enabled = accepted
        ? await _service.isEnabled(isKidsMode: widget.isKidsMode)
        : false;
    final sources = (accepted && enabled)
        ? await _service.listSources()
        : const <CommunitySourceDefinition>[];
    if (!mounted || gen != _feedGen) return;
    setState(() {
      _disclaimerAccepted = accepted;
      _bridgeEnabled = enabled;
      _sources = sources;
      _selectedSourceId = _pickInitialSourceId(sources);
      _initializing = false;
    });
    if (accepted &&
        enabled &&
        _selectedSource != null &&
        _selectedSource!.enabled) {
      unawaited(_loadFeed(page: 1));
    }
  }

  String? _pickInitialSourceId(List<CommunitySourceDefinition> sources) {
    if (sources.isEmpty) return null;
    for (final s in sources) {
      if (s.enabled) return s.id;
    }
    return sources.first.id;
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<bool> _ensureDisclaimerAccepted() async {
    if (!_isAvailable) return false;
    if (_disclaimerAccepted && _bridgeEnabled) return true;
    if (!_disclaimerAccepted) {
      final accepted = await showCommunitySourceDisclaimerDialog(context);
      if (!accepted || !mounted) return false;
      await _service.acceptDisclaimer(isKidsMode: widget.isKidsMode);
    } else {
      await _service.setEnabled(true, isKidsMode: widget.isKidsMode);
    }
    final sources = await _service.listSources();
    if (!mounted) return false;
    setState(() {
      _disclaimerAccepted = true;
      _bridgeEnabled = true;
      _sources = sources;
      _selectedSourceId = _pickInitialSourceId(sources);
    });
    if (_selectedSource != null && _selectedSource!.enabled) {
      unawaited(_loadFeed(page: 1));
    }
    return true;
  }

  Future<bool> _confirmDestructiveAction({
    required Key confirmButtonKey,
    required String title,
    required String body,
    required String confirmLabel,
  }) async {
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final colors = context.firaColors;
    final confirmed = await showFiraAdaptiveDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => FiraAdaptiveDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              l10n?.communityDisclaimerCancelBtn ??
                  pluginText(
                    ctx,
                    en: 'Cancel',
                    zhHans: '取消',
                    zhHant: '取消',
                    ja: 'キャンセル',
                  ),
            ),
          ),
          FilledButton(
            key: confirmButtonKey,
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: colors.onAccent,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _revokeConsent() async {
    // TODO(l10n-051): migrate communityRevokeConfirm* to ARB
    final confirmed = await _confirmDestructiveAction(
      confirmButtonKey: const Key('community_revoke_confirm_btn'),
      title:
          Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          )?.communityRevokeTooltip ??
          pluginText(
            context,
            en: 'Revoke consent & clear sources',
            zhHans: '撤回同意并清空全部源',
            zhHant: '撤回同意並清除全部來源',
            ja: '同意を撤回し全ソースを削除',
          ),
      body: pluginText(
        context,
        en: 'This will disable Community Source Bridge and permanently remove all imported third-party sources. Continue?',
        zhHans: '此操作将关闭通用社区源桥接，并永久清空全部已导入的第三方源。确认继续？',
        zhHant: '此操作將關閉通用社群來源橋接，並永久清除全部已匯入的第三方來源。確定繼續？',
        ja: 'コミュニティソースブリッジを無効化し、インポート済みのすべてのサードパーティソースを完全に削除します。続行しますか？',
      ),
      confirmLabel: pluginText(
        context,
        en: 'Clear All',
        zhHans: '确认清空',
        zhHant: '確認清除',
        ja: 'すべて削除',
      ),
    );
    if (!confirmed || !mounted) return;
    _feedGen++;
    await _service.revokeDisclaimerAndClear();
    if (!mounted) return;
    setState(() {
      _disclaimerAccepted = false;
      _bridgeEnabled = false;
      _loadingFeed = false;
      _sources = const [];
      _selectedSourceId = null;
      _categories = const [];
      _selectedCategoryId = null;
      _page = null;
      _activeKeyword = '';
      _error = null;
    });
    _snack(
      Localizations.of<AppLocalizations>(context, AppLocalizations)?.communitySourceRevokedSnack ??
          pluginText(context, en: 'Consent revoked and all imported community sources cleared.', zhHans: '已撤回同意并清空全部已导入的社区源。', zhHant: '已撤回同意並清除全部已匯入的社群來源。', ja: '同意を撤回し、インポート済みのコミュニティソースをすべて削除しました。'),
    );
  }

  Future<void> _loadFeed({int page = 1}) async {
    final source = _selectedSource;
    if (source == null || !source.enabled || !_bridgeEnabled) return;
    final gen = ++_feedGen;
    setState(() {
      _loadingFeed = true;
      _error = null;
      _currentPageNumber = page;
    });
    try {
      final result = _activeKeyword.isNotEmpty
          ? await _service.search(
              source,
              keyword: _activeKeyword,
              page: page,
              isKidsMode: widget.isKidsMode,
            )
          : await _service.browse(
              source,
              categoryId: _selectedCategoryId,
              page: page,
              isKidsMode: widget.isKidsMode,
            );
      if (!mounted || gen != _feedGen) return;
      setState(() {
        _page = result;
        if (result.categories.isNotEmpty) {
          _categories = result.categories;
        }
        _loadingFeed = false;
      });
    } catch (e) {
      if (!mounted || gen != _feedGen) return;
      setState(() {
        _error = sanitizeCommunitySourceError(context, e);
        _loadingFeed = false;
      });
    }
  }

  Future<void> _selectSource(CommunitySourceDefinition source) async {
    _feedGen++;
    setState(() {
      _selectedSourceId = source.id;
      _categories = const [];
      _selectedCategoryId = null;
      _page = null;
      _activeKeyword = '';
      _searchCtrl.clear();
      _loadingFeed = false;
      _error = null;
    });
    if (source.enabled) {
      await _loadFeed(page: 1);
    }
  }

  Future<void> _toggleSourceEnabled(CommunitySourceDefinition source) async {
    final updated = await _service.toggleSource(source.id, !source.enabled);
    final refreshed = await _service.listSources();
    if (!mounted) return;
    setState(() => _sources = refreshed);
    if (updated != null &&
        updated.enabled &&
        updated.id == _selectedSourceId) {
      await _loadFeed(page: 1);
    } else if (updated != null &&
        !updated.enabled &&
        updated.id == _selectedSourceId) {
      _feedGen++;
      setState(() {
        _loadingFeed = false;
        _page = null;
      });
    }
  }

  Future<void> _removeSource(CommunitySourceDefinition source) async {
    // TODO(l10n-051): migrate communityRemoveConfirm* to ARB
    final confirmed = await _confirmDestructiveAction(
      confirmButtonKey: const Key('community_remove_source_confirm_btn'),
      title:
          Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          )?.communityRemoveSourceMenu ??
          pluginText(
            context,
            en: 'Remove Source',
            zhHans: '删除该源',
            zhHant: '移除此來源',
            ja: 'ソースを削除',
          ),
      body: pluginText(
        context,
        en: 'Remove "${source.name}" from your Community Source list?',
        zhHans: '确认从社区源列表中删除「${source.name}」？',
        zhHant: '確定從社群來源清單中移除「${source.name}」？',
        ja: '「${source.name}」をコミュニティソース一覧から削除しますか？',
      ),
      confirmLabel: pluginText(
        context,
        en: 'Remove',
        zhHans: '删除',
        zhHant: '移除',
        ja: '削除',
      ),
    );
    if (!confirmed || !mounted) return;
    _feedGen++;
    await _service.removeSource(source.id);
    final refreshed = await _service.listSources();
    if (!mounted) return;
    setState(() {
      _sources = refreshed;
      _loadingFeed = false;
      if (_selectedSourceId == source.id) {
        _selectedSourceId = _pickInitialSourceId(refreshed);
        _categories = const [];
        _selectedCategoryId = null;
        _page = null;
        _error = null;
      }
    });
    if (_selectedSource != null && _selectedSource!.enabled) {
      await _loadFeed(page: 1);
    }
  }

  Future<void> _openAddSourceSheet() async {
    if (!await _ensureDisclaimerAccepted() || !mounted) return;
    final sheetTitle =
        Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityAddSourceTitle ??
        pluginText(context, en: 'Add Community Source', zhHans: '添加社区源', zhHant: '新增社群來源', ja: 'コミュニティソースを追加');
    final imported =
        await showFiraAdaptiveSheet<List<CommunitySourceDefinition>>(
          context: context,
          title: sheetTitle,
          maxDialogWidth: 560,
          builder: (_) => CommunityAddSourceSheet(
            service: _service,
            isKidsMode: widget.isKidsMode,
            onOpenQrImport: widget.onOpenQrImport,
          ),
        );
    if (imported == null || imported.isEmpty || !mounted) return;
    final refreshed = await _service.listSources();
    if (!mounted) return;
    setState(() {
      _sources = refreshed;
      _selectedSourceId = imported.first.id;
      _categories = const [];
      _selectedCategoryId = null;
      _activeKeyword = '';
      _searchCtrl.clear();
      _error = null;
    });
    _snack(
      Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityImportSuccessSnack(imported.length) ??
          pluginText(context, en: 'Imported ${imported.length} community source(s).', zhHans: '已导入 ${imported.length} 个社区源。', zhHant: '已匯入 ${imported.length} 個社群來源。', ja: '${imported.length} 件のコミュニティソースをインポートしました。'),
    );
    await _loadFeed(page: 1);
  }

  Future<void> _openItemDetail(CommunityVodItem item) async {
    final source = _selectedSource;
    if (source == null) return;
    await showFiraAdaptiveSheet<void>(
      context: context,
      title: item.title,
      subtitle: source.name,
      maxDialogWidth: 640,
      builder: (_) => CommunityItemDetailSheet(
        item: item,
        source: source,
        service: _service,
        isKidsMode: widget.isKidsMode,
        onPlayStream: widget.onPlayStream,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gutter = FiraAdaptiveInfo.of(context).horizontalGutter;

    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final pageTitle =
        l10n?.communityBridgeTitle ??
        pluginText(context, en: 'Community Source Bridge', zhHans: '通用社区源桥接', zhHant: '通用社群來源橋接', ja: 'コミュニティソースブリッジ');

    return Scaffold(
      key: const Key('community_source_browser_page'),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.xs,
              ),
              child: FiraPageHeader(
                leading: IconButton(
                  key: const Key('community_back_btn'),
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                title: pageTitle,
                subtitle: (_disclaimerAccepted && _bridgeEnabled)
                    ? (l10n?.communitySourcesCountSubtitle(_sources.length) ??
                          pluginText(context, en: '${_sources.length} user-imported source(s)', zhHans: '已导入 ${_sources.length} 个用户自选源', zhHant: '已匯入 ${_sources.length} 個使用者自選來源', ja: '${_sources.length} 件のインポート済みソース'))
                    : null,
                actions: [
                  if (_isAvailable && _disclaimerAccepted && _bridgeEnabled) ...[
                    FilledButton.icon(
                      key: const Key('community_add_source_btn'),
                      onPressed: () => unawaited(_openAddSourceSheet()),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(
                        l10n?.communityAddSourceBtn ??
                            pluginText(context, en: 'Add Source', zhHans: '添加源', zhHant: '新增來源', ja: 'ソース追加'),
                      ),
                    ),
                    IconButton(
                      key: const Key('community_revoke_btn'),
                      tooltip:
                          l10n?.communityRevokeTooltip ??
                          pluginText(context, en: 'Revoke consent & clear sources', zhHans: '撤回同意并清空全部源', zhHant: '撤回同意並清除全部來源', ja: '同意を撤回し全ソースを削除'),
                      onPressed: () => unawaited(_revokeConsent()),
                      icon: const Icon(Icons.delete_sweep_outlined),
                    ),
                  ],
                ],
              ),
            ),
            if (!_initializing && _isAvailable)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: gutter,
                  vertical: FiraSpacing.xs,
                ),
                child: const CommunityUnofficialBanner(),
              ),
            Expanded(
              child: _initializing
                  ? const Center(child: CircularProgressIndicator())
                  : !_isAvailable
                  ? _buildUnavailableState(context, gutter)
                  : (!_disclaimerAccepted || !_bridgeEnabled)
                  ? _buildConsentGateState(context, gutter)
                  : _buildBrowserBody(context, gutter),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnavailableState(BuildContext context, double gutter) {
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final title = widget.isKidsMode
        ? (l10n?.communityUnavailableKidsTitle ?? pluginText(context, en: 'Blocked in Kids Mode', zhHans: '儿童模式下已屏蔽', zhHant: '兒童模式下已封鎖', ja: 'キッズモードでは利用不可'))
        : (l10n?.communityUnavailableAppStoreTitle ?? pluginText(context, en: 'Unavailable on App Store Build', zhHans: 'App Store 版本不可用', zhHant: 'App Store 版本不可用', ja: 'App Store 版では利用不可'));
    final body = widget.isKidsMode
        ? (l10n?.communityUnavailableKidsBody ?? pluginText(context, en: 'Third-party community sources are automatically disabled while Kids Mode is active.', zhHans: '启用儿童模式时，所有第三方社区源均会自动关闭并隐藏。', zhHant: '啟用兒童模式時，所有第三方社群來源均會自動關閉並隱藏。', ja: 'キッズモードが有効な間は、サードパーティ製コミュニティソースは自動的に無効化されます。'))
        : (l10n?.communityUnavailableAppStoreBody ?? pluginText(context, en: 'Community Source Bridge is disabled in App Store distribution builds.', zhHans: '通用社区源桥接在 App Store 发行版中已完全关闭。', zhHant: '通用社群來源橋接在 App Store 發行版中已完全關閉。', ja: 'コミュニティソースブリッジは App Store 配布ビルドでは無効化されています。'));

    return Center(
      key: const Key('community_unavailable_state'),
      child: Padding(
        padding: EdgeInsets.all(gutter),
        child: FiraEmptyState(
          pose: FiraMascotPose.sleeping,
          title: title,
          body: body,
          mascotSize: 96,
        ),
      ),
    );
  }

  Widget _buildConsentGateState(BuildContext context, double gutter) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      key: const Key('community_consent_gate'),
      child: SingleChildScrollView(
        padding: EdgeInsets.all(gutter),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const CommunityUnofficialBadge(),
                const SizedBox(height: FiraSpacing.md),
                Text(
                  Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityConsentGateTitle ??
                      pluginText(context, en: 'Disabled by Default · Informed Consent Required', zhHans: '默认关闭 · 需阅读并同意免责声明', zhHant: '預設關閉 · 須閱讀並同意免責聲明', ja: '初期設定は無効 · 免責事項への同意が必要'),
                  style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityConsentGateBody ??
                      pluginText(context, en: 'FirePlayer ships zero built-in feeds or subscriptions. Enable this neutral parser only if you intend to import your own community-authored JSON/XML sources.', zhHans: 'FirePlayer 零内置任何点播源或订阅列表。仅当您希望自行导入第三方社区编写的通用 JSON/XML 源时再启用此中立解析器。', zhHant: 'FirePlayer 零內建任何隨選來源或訂閱清單。僅當您希望自行匯入第三方社群編寫的通用 JSON/XML 來源時再啟用此中立解析器。', ja: 'FirePlayer には初期フィードや購読リストは含まれません。ご自身でコミュニティ作成の JSON/XML ソースをインポートする場合のみ有効化してください。'),
                  style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
                ),
                const SizedBox(height: FiraSpacing.lg),
                FilledButton.icon(
                  key: const Key('community_open_disclaimer_btn'),
                  onPressed: () => unawaited(_ensureDisclaimerAccepted()),
                  icon: const Icon(Icons.verified_user_outlined, size: 18),
                  label: Text(
                    Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityReviewDisclaimerBtn ??
                        pluginText(context, en: 'Review Disclaimer & Enable', zhHans: '阅读免责声明并启用', zhHant: '閱讀免責聲明並啟用', ja: '免責事項を確認して有効化'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBrowserBody(BuildContext context, double gutter) {
    final colors = context.firaColors;
    final selected = _selectedSource;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sources.isNotEmpty)
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: gutter),
              itemCount: _sources.length,
              separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.sm),
              itemBuilder: (ctx, idx) {
                final src = _sources[idx];
                return CommunitySourcePill(
                  key: Key('community_source_pill_${src.id}'),
                  source: src,
                  selected: src.id == selected?.id,
                  onTap: () => unawaited(_selectSource(src)),
                  onToggleEnabled: () => unawaited(_toggleSourceEnabled(src)),
                  onRemove: () => unawaited(_removeSource(src)),
                );
              },
            ),
          ),
        if (selected != null) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.sm,
              gutter,
              FiraSpacing.xs,
            ),
            child: TextField(
              key: const Key('community_search_input'),
              controller: _searchCtrl,
              onSubmitted: (q) {
                setState(() => _activeKeyword = q.trim());
                unawaited(_loadFeed(page: 1));
              },
              decoration: InputDecoration(
                hintText:
                    Localizations.of<AppLocalizations>(
                      context,
                      AppLocalizations,
                    )?.communitySearchHint(selected.name) ??
                    pluginText(context, en: 'Search inside ${selected.name}...', zhHans: '在 ${selected.name} 中搜索...', zhHant: '在 ${selected.name} 中搜尋...', ja: '${selected.name} 内を検索...'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_activeKeyword.isNotEmpty)
                      IconButton(
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _activeKeyword = '');
                          unawaited(_loadFeed(page: 1));
                        },
                        icon: const Icon(Icons.clear_rounded, size: 18),
                      ),
                    IconButton(
                      key: const Key('community_search_btn'),
                      onPressed: () {
                        setState(
                          () => _activeKeyword = _searchCtrl.text.trim(),
                        );
                        unawaited(_loadFeed(page: 1));
                      },
                      icon: const Icon(Icons.arrow_forward_rounded),
                    ),
                  ],
                ),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          if (_categories.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: gutter),
                children: [
                  ChoiceChip(
                    key: const Key('community_category_all'),
                    label: Text(
                      Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityCategoryAll ??
                          pluginText(context, en: 'All', zhHans: '全部', zhHant: '全部', ja: 'すべて'),
                    ),
                    selected: _selectedCategoryId == null,
                    onSelected: (_) {
                      setState(() {
                        _selectedCategoryId = null;
                        _activeKeyword = '';
                        _searchCtrl.clear();
                      });
                      unawaited(_loadFeed(page: 1));
                    },
                  ),
                  for (final cat in _categories) ...[
                    const SizedBox(width: FiraSpacing.xs),
                    ChoiceChip(
                      key: Key('community_category_${cat.id}'),
                      label: Text(cat.name),
                      selected: _selectedCategoryId == cat.id,
                      onSelected: (_) {
                        setState(() {
                          _selectedCategoryId = cat.id;
                          _activeKeyword = '';
                          _searchCtrl.clear();
                        });
                        unawaited(_loadFeed(page: 1));
                      },
                    ),
                  ],
                ],
              ),
            ),
        ],
        if (_loadingFeed) const LinearProgressIndicator(minHeight: 2),
        if (_error != null && (_page?.items.isNotEmpty ?? false))
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: gutter,
              vertical: FiraSpacing.xs,
            ),
            child: FiraSurfaceCard(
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
                  OutlinedButton(
                    key: const Key('community_feed_retry_btn'),
                    onPressed: _loadingFeed
                        ? null
                        : () => unawaited(_loadFeed(page: _currentPageNumber)),
                    child: Text(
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
          ),
        Expanded(
          child: _sources.isEmpty
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.all(gutter),
                    child: FiraEmptyState(
                      pose: FiraMascotPose.thinking,
                      title:
                          Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityEmptySourcesTitle ??
                          pluginText(context, en: 'No Community Sources Added', zhHans: '尚未添加社区源', zhHant: '尚未新增社群來源', ja: 'コミュニティソースが未追加です'),
                      body:
                          Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityEmptySourcesBody ??
                          pluginText(context, en: 'Tap "Add Source" above to import a user-supplied JSON/XML feed URL or subscription manifest.', zhHans: '点击上方“添加源”，导入您自备的通用 JSON/XML 点播源地址或订阅清单。', zhHant: '點擊上方「新增來源」，匯入您自備的通用 JSON/XML 隨選來源網址或訂閱清單。', ja: '上の「ソース追加」から、ご自身で用意した JSON/XML フィード URL や購読マニフェストを追加してください。'),
                      mascotSize: 96,
                    ),
                  ),
                )
              : selected != null && !selected.enabled
              ? Center(
                  child: FiraEmptyState(
                    pose: FiraMascotPose.sleeping,
                    title:
                        Localizations.of<AppLocalizations>(context, AppLocalizations)?.communitySourcePausedTitle ??
                        pluginText(context, en: 'Source Disabled', zhHans: '该源已停用', zhHant: '此來源已停用', ja: 'ソースが無効です'),
                    body: selected.name,
                    mascotSize: 84,
                  ),
                )
              : _buildPosterGrid(context, gutter),
        ),
      ],
    );
  }

  Widget _buildPosterGrid(BuildContext context, double gutter) {
    final items = _page?.items ?? const <CommunityVodItem>[];
    if (_error != null && items.isEmpty && !_loadingFeed) {
      return Center(
        key: const Key('community_feed_error_state'),
        child: Padding(
          padding: EdgeInsets.all(gutter),
          child: FiraEmptyState(
            pose: FiraMascotPose.shocked,
            // TODO(l10n-051): migrate communityFeedLoadFailedTitle to ARB
            title: pluginText(
              context,
              en: 'Failed to Load Feed',
              zhHans: '加载社区源失败',
              zhHant: '載入社群來源失敗',
              ja: 'フィードの読み込みに失敗しました',
            ),
            body: _error!,
            mascotSize: 88,
            primaryAction: FilledButton.icon(
              key: const Key('community_feed_retry_btn'),
              onPressed: () => unawaited(_loadFeed(page: _currentPageNumber)),
              icon: const Icon(Icons.refresh_rounded, size: 18),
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
          ),
        ),
      );
    }
    if (items.isEmpty && !_loadingFeed) {
      return Center(
        child: FiraEmptyState(
          pose: FiraMascotPose.thinking,
          title:
              Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityNoResultsTitle ??
              pluginText(context, en: 'No Videos Found', zhHans: '暂无匹配内容', zhHant: '暫無相符內容', ja: '動画が見つかりません'),
          body: _activeKeyword.isNotEmpty
              ? _activeKeyword
              : (_selectedSource?.name ?? ''),
          mascotSize: 88,
        ),
      );
    }

    final pageCount = _page?.pageCount ?? 1;
    return Column(
      children: [
        Expanded(
          child: GridView.builder(
            key: const Key('community_poster_grid'),
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.sm,
              gutter,
              FiraSpacing.lg,
            ),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: FiraSizes.posterGridMin + 24,
              mainAxisSpacing: FiraSpacing.md,
              crossAxisSpacing: FiraSpacing.md,
              childAspectRatio: 0.64,
            ),
            itemCount: items.length,
            itemBuilder: (ctx, idx) {
              final item = items[idx];
              return CommunityVodPosterCard(
                key: Key('community_vod_card_${item.id}'),
                item: item,
                httpClient: _service.httpClient,
                onTap: () => unawaited(_openItemDetail(item)),
              );
            },
          ),
        ),
        if (pageCount > 1)
          Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.xs,
              gutter,
              MediaQuery.paddingOf(context).bottom + FiraSpacing.sm,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: !_loadingFeed && _currentPageNumber > 1
                      ? () => unawaited(_loadFeed(page: _currentPageNumber - 1))
                      : null,
                  child: Text(
                    Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityPrevPageBtn ??
                        pluginText(context, en: 'Prev', zhHans: '上一页', zhHant: '上一頁', ja: '前へ'),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                  ),
                  child: Text('$_currentPageNumber / $pageCount'),
                ),
                OutlinedButton(
                  onPressed: !_loadingFeed && _currentPageNumber < pageCount
                      ? () => unawaited(_loadFeed(page: _currentPageNumber + 1))
                      : null,
                  child: Text(
                    Localizations.of<AppLocalizations>(context, AppLocalizations)?.communityNextPageBtn ??
                        pluginText(context, en: 'Next', zhHans: '下一页', zhHant: '下一頁', ja: '次へ'),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
