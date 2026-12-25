// Isolated Private / NSFW Vault page with in-memory session lock, auto-lock on
// background lifecycle, discreet blur toggle, release code search, facets, and
// local cover cropping (Obsidian Cinema).

import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_mascot.dart';
import 'media_detail_page.dart';
import 'nsfw_pin_dialog.dart';

/// Reads the Official NSFW Plugin configuration snapshot (gracefully defaults to
/// disabled when unavailable or on error).
final nsfwPluginConfigProvider = FutureProvider<FiraNsfwPluginConfig>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  final core = ref.watch(firaCoreProvider);
  try {
    return await core.getNsfwPluginConfig();
  } catch (_) {
    return const FiraNsfwPluginConfig();
  }
});

/// Private / NSFW Vault page.
///
/// - Defaults to locked in-memory on every open (`_unlocked == false`).
/// - Automatically locks whenever the app enters `paused` or `hidden`.
/// - Queries ZERO NSFW items or facets while disabled or locked.
class NsfwVaultPage extends ConsumerStatefulWidget {
  const NsfwVaultPage({super.key});

  @override
  ConsumerState<NsfwVaultPage> createState() => _NsfwVaultPageState();
}

class _NsfwVaultPageState extends ConsumerState<NsfwVaultPage>
    with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();

  bool _unlocked = false;
  bool _blurInitialized = false;
  bool _blurThumbnails = true;

  // Active filter state (only queried while unlocked & enabled).
  String _query = '';
  String? _selectedActor;
  String? _selectedStudio;
  String? _selectedSeries;
  bool _subtitledOnly = false;
  bool _uncensoredOnly = false;
  String? _selectedKind;
  String _sortBy = 'added_desc';

  bool _loadingData = false;
  String? _loadError;
  List<FiraNsfwMediaItem> _items = const [];
  FiraNsfwFacets _facets = const FiraNsfwFacets();
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _lockVault();
    }
  }

  bool get _hasActiveFilters =>
      _query.trim().isNotEmpty ||
      _selectedActor != null ||
      _selectedStudio != null ||
      _selectedSeries != null ||
      _subtitledOnly ||
      _uncensoredOnly ||
      _selectedKind != null;

  FiraNsfwLibraryFilter _buildFilter() => FiraNsfwLibraryFilter(
    query: _query.trim().isEmpty ? null : _query.trim(),
    actor: _selectedActor,
    studio: _selectedStudio,
    series: _selectedSeries,
    subtitledOnly: _subtitledOnly,
    uncensoredOnly: _uncensoredOnly,
    kind: _selectedKind,
    sortBy: _sortBy,
    limit: 200,
    offset: 0,
  );

  void _lockVault() {
    if (!_unlocked && _items.isEmpty) return;
    _loadGeneration++;
    if (!mounted) {
      _unlocked = false;
      _items = const [];
      _facets = const FiraNsfwFacets();
      return;
    }
    setState(() {
      _unlocked = false;
      _loadingData = false;
      _loadError = null;
      _items = const [];
      _facets = const FiraNsfwFacets();
    });
  }

  Future<void> _unlockVault(FiraNsfwPluginConfig config) async {
    if (!config.enabled) return;
    if (config.hasVaultPin) {
      final verified = await showNsfwPinDialog(
        context,
        mode: NsfwPinDialogMode.unlock,
        hasExistingPin: true,
      );
      if (verified != true || !mounted) return;
    }
    setState(() {
      _unlocked = true;
      if (!_blurInitialized) {
        _blurThumbnails = config.blurThumbnails;
        _blurInitialized = true;
      }
    });
    await _loadVaultData(includeFacets: true);
  }

  Future<void> _loadVaultData({bool includeFacets = false}) async {
    if (!_unlocked) return;
    final gen = ++_loadGeneration;
    setState(() {
      _loadingData = true;
      _loadError = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final itemsFuture = core.listNsfwMedia(_buildFilter());
      final facetsFuture = includeFacets ? core.listNsfwFacets() : null;
      final items = await itemsFuture;
      final facets = facetsFuture != null ? await facetsFuture : _facets;
      if (!mounted || gen != _loadGeneration || !_unlocked) return;
      setState(() {
        _items = items;
        _facets = facets;
        _loadingData = false;
      });
    } catch (e) {
      if (!mounted || gen != _loadGeneration || !_unlocked) return;
      setState(() {
        _loadError = '$e';
        _loadingData = false;
      });
    }
  }

  void _clearAllFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _selectedActor = null;
      _selectedStudio = null;
      _selectedSeries = null;
      _subtitledOnly = false;
      _uncensoredOnly = false;
      _selectedKind = null;
    });
    unawaited(_loadVaultData());
  }

  void _showSnack(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openPinSettings(FiraNsfwPluginConfig config) async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final updated = await showNsfwPinDialog(
      context,
      mode: NsfwPinDialogMode.setPin,
      hasExistingPin: config.hasVaultPin,
    );
    if (updated == true && mounted) {
      ref.invalidate(nsfwPluginConfigProvider);
      _showSnack(zh ? '隐私库 PIN 码设置已更新。' : 'Vault PIN settings updated.');
    }
  }

  Future<void> _cropCover(FiraNsfwMediaItem entry) async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      await ref.read(firaCoreProvider).cropNsfwPosterFromFanart(entry.item.id);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      _showSnack(zh ? '封面已裁剪为 2:3 竖版海报。' : 'Cover cropped to 2:3 portrait.');
      await _loadVaultData();
    } catch (e) {
      _showSnack(zh ? '裁剪封面失败：$e' : 'Failed to crop cover: $e');
    }
  }

  Future<void> _moveOutOfVault(FiraNsfwMediaItem entry) async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      await ref.read(firaCoreProvider).setItemNsfw(entry.item.id, false);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      _showSnack(zh ? '已移出隐私片库。' : 'Moved out of Private Vault.');
      await _loadVaultData(includeFacets: true);
    } catch (e) {
      _showSnack(zh ? '操作失败：$e' : 'Action failed: $e');
    }
  }

  Future<void> _openItemActions(FiraNsfwMediaItem entry) async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final action = await showFiraAdaptiveSheet<String>(
      context: context,
      title: entry.releaseCode?.trim().isNotEmpty == true
          ? '${entry.releaseCode} · ${entry.item.title}'
          : entry.item.title,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: FiraGroupedList(
          children: [
            FiraListRow(
              key: Key('nsfw_action_crop_cover_${entry.item.id}'),
              icon: Icons.crop_portrait_rounded,
              title: zh ? '裁剪封面 (2:3)' : 'Crop Cover (2:3)',
              subtitle: zh
                  ? '从本地横版封面右侧自动裁剪 2:3 海报'
                  : 'Crop right half of landscape fanart to 2:3 portrait',
              onTap: () => Navigator.of(ctx).pop('crop'),
            ),
            FiraListRow(
              key: Key('nsfw_action_remove_vault_${entry.item.id}'),
              icon: Icons.drive_file_move_outlined,
              title: zh ? '移出隐私片库' : 'Move out of Private Vault',
              subtitle: zh ? '恢复显示在常规片库中' : 'Return this item to the standard library',
              onTap: () => Navigator.of(ctx).pop('remove'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
          child: Text(zh ? '关闭' : 'Close'),
        ),
      ],
    );
    if (!mounted || action == null) return;
    if (action == 'crop') await _cropCover(entry);
    if (action == 'remove') await _moveOutOfVault(entry);
  }

  Future<void> _openDetail(FiraNsfwMediaItem entry) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MediaDetailPage(initialItem: entry.item)),
    );
    if (mounted && _unlocked) unawaited(_loadVaultData(includeFacets: true));
  }

  int _resolveColumns(FiraAdaptiveInfo adaptive) => switch (adaptive.widthClass) {
    WindowWidthClass.compact => adaptive.size.width >= 480 ? 3 : 2,
    WindowWidthClass.medium => 4,
    WindowWidthClass.expanded => 5,
    WindowWidthClass.large => 6,
    WindowWidthClass.extraLarge => 7,
  };

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final configAsync = ref.watch(nsfwPluginConfigProvider);
    final vaultTitle = zh ? '隐私片库' : 'Private Vault';

    return Scaffold(
      body: SafeArea(
        child: configAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => _buildDisabledBody(context, gutter, vaultTitle, zh),
          data: (config) {
            if (!config.enabled) return _buildDisabledBody(context, gutter, vaultTitle, zh);
            if (!_unlocked) return _buildLockedBody(context, gutter, vaultTitle, config, zh);
            return _buildUnlockedBody(context, adaptive, gutter, vaultTitle, config, zh);
          },
        ),
      ),
    );
  }

  Widget _buildBackButton(BuildContext context, bool zh) => IconButton(
    key: const Key('nsfw_vault_back_btn'),
    tooltip: zh ? '返回' : 'Back',
    onPressed: () => Navigator.of(context).maybePop(),
    icon: const Icon(Icons.arrow_back_rounded),
  );

  Widget _buildDisabledBody(BuildContext context, double gutter, String vaultTitle, bool zh) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FiraPageHeader(
        title: vaultTitle,
        leading: _buildBackButton(context, zh),
        padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, FiraSpacing.sm),
      ),
      Expanded(
        child: FiraEmptyState(
          key: const Key('nsfw_vault_disabled_view'),
          pose: FiraMascotPose.sleeping,
          title: zh ? '隐私片库未启用' : 'Private Vault Disabled',
          body: zh
              ? '请先在插件中心启用「官方 NSFW 元数据插件」以访问隔离的本地隐私片库。未启用时不会加载或显示任何隐私数据。'
              : 'Enable the Official NSFW Metadata Plugin in Plugins Hub to access your isolated local Private Vault. No private data is queried while disabled.',
          primaryAction: OutlinedButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: Text(zh ? '返回片库' : 'Back to Library'),
          ),
        ),
      ),
    ],
  );

  Widget _buildLockedBody(
    BuildContext context,
    double gutter,
    String vaultTitle,
    FiraNsfwPluginConfig config,
    bool zh,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FiraPageHeader(
          title: vaultTitle,
          leading: _buildBackButton(context, zh),
          padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, FiraSpacing.sm),
        ),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(gutter),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: FiraSurfaceCard(
                  key: const Key('nsfw_vault_locked_view'),
                  padding: const EdgeInsets.all(FiraSpacing.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline_rounded, size: 36, color: colors.onSurfaceVariant),
                      const SizedBox(height: FiraSpacing.md),
                      Text(
                        zh ? '隐私片库已锁定' : 'Private Vault Locked',
                        textAlign: TextAlign.center,
                        style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      Text(
                        config.hasVaultPin
                            ? (zh ? '输入隐私库 PIN 码以解锁当前会话。应用退到后台时会自动重新锁定。' : 'Enter your Vault PIN to unlock this session. The vault auto-locks when the app moves to the background.')
                            : (zh ? '解锁当前会话以浏览隔离的本地隐私片库。应用退到后台时会自动重新锁定。' : 'Unlock this session to browse your isolated local Private Vault. The vault auto-locks when the app moves to the background.'),
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
                      ),
                      const SizedBox(height: FiraSpacing.xl),
                      FilledButton.icon(
                        key: const Key('nsfw_vault_unlock_btn'),
                        onPressed: () => unawaited(_unlockVault(config)),
                        icon: Icon(config.hasVaultPin ? Icons.pin_outlined : Icons.lock_open_rounded, size: 18),
                        label: Text(zh ? '解锁隐私片库' : 'Unlock Vault'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUnlockedBody(
    BuildContext context,
    FiraAdaptiveInfo adaptive,
    double gutter,
    String vaultTitle,
    FiraNsfwPluginConfig config,
    bool zh,
  ) {
    final colors = context.firaColors;
    final columns = _resolveColumns(adaptive);
    final subtitle = _facets.totalItems > 0
        ? (zh ? '共 ${_facets.totalItems} 项隔离内容' : '${_facets.totalItems} private items')
        : (zh ? '当前会话已解锁' : 'Unlocked for this session');
    final sortOptions = <(String, String)>[
      ('added_desc', zh ? '最近添加' : 'Recently Added'),
      ('release_code_asc', zh ? '番号 A–Z' : 'Release Code A–Z'),
      ('title_asc', zh ? '标题 A–Z' : 'Title A–Z'),
      ('year_desc', zh ? '年份倒序' : 'Newest Year'),
      ('rating_desc', zh ? '评分最高' : 'Highest Rated'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FiraPageHeader(
          title: vaultTitle,
          subtitle: subtitle,
          leading: _buildBackButton(context, zh),
          padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, FiraSpacing.md),
          actions: [
            Tooltip(
              message: _blurThumbnails ? (zh ? '关闭封面模糊' : 'Disable Thumbnail Blur') : (zh ? '开启封面模糊' : 'Blur Thumbnails'),
              child: OutlinedButton.icon(
                key: const Key('nsfw_vault_blur_btn'),
                onPressed: () => setState(() => _blurThumbnails = !_blurThumbnails),
                icon: Icon(_blurThumbnails ? Icons.blur_on_rounded : Icons.blur_off_rounded, size: 17),
                label: Text(
                  adaptive.isCompact
                      ? (zh ? '模糊' : 'Blur')
                      : (_blurThumbnails ? (zh ? '已模糊' : 'Blurred') : (zh ? '清晰' : 'Clear')),
                ),
              ),
            ),
            IconButton(
              key: const Key('nsfw_vault_pin_btn'),
              tooltip: config.hasVaultPin ? (zh ? '修改 PIN 码' : 'Change Vault PIN') : (zh ? '设置 PIN 码' : 'Set Vault PIN'),
              onPressed: () => unawaited(_openPinSettings(config)),
              icon: Icon(config.hasVaultPin ? Icons.verified_user_outlined : Icons.pin_outlined, size: 20),
            ),
            FilledButton.tonalIcon(
              key: const Key('nsfw_vault_lock_btn'),
              onPressed: _lockVault,
              icon: const Icon(Icons.lock_outline_rounded, size: 17),
              label: Text(zh ? '锁定' : 'Lock'),
            ),
          ],
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('nsfw_vault_search_input'),
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onChanged: (value) {
                    setState(() => _query = value);
                    unawaited(_loadVaultData());
                  },
                  onSubmitted: (value) {
                    setState(() => _query = value);
                    unawaited(_loadVaultData());
                  },
                  decoration: InputDecoration(
                    hintText: zh ? '搜索番号 (如 ABC-123) 或标题' : 'Search release code (ABC-123) or title',
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            key: const Key('nsfw_vault_search_clear_btn'),
                            tooltip: zh ? '清除' : 'Clear',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                              unawaited(_loadVaultData());
                            },
                            icon: const Icon(Icons.close_rounded, size: 18),
                          )
                        : null,
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              PopupMenuButton<String>(
                key: const Key('nsfw_vault_sort_btn'),
                tooltip: zh ? '排序' : 'Sort',
                onSelected: (next) {
                  setState(() => _sortBy = next);
                  unawaited(_loadVaultData());
                },
                itemBuilder: (_) => [
                  for (final s in sortOptions) PopupMenuItem(value: s.$1, child: Text(s.$2)),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md, vertical: FiraSpacing.sm + 2),
                  decoration: BoxDecoration(
                    color: colors.surfaceVariant,
                    borderRadius: BorderRadius.circular(FiraRadius.control),
                    border: Border.all(color: colors.hairlineBorder),
                  ),
                  child: Icon(Icons.sort_rounded, size: 18, color: colors.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
        _buildFilterBar(gutter, zh),
        _buildFacetRows(gutter, zh),
        Expanded(child: _buildGridArea(gutter, columns, zh)),
      ],
    );
  }

  Widget _buildFilterBar(double gutter, bool zh) {
    final allSelected =
        !_subtitledOnly &&
        !_uncensoredOnly &&
        _selectedKind == null &&
        _selectedActor == null &&
        _selectedStudio == null &&
        _selectedSeries == null;

    String withCount(String label, int count) =>
        count > 0 ? '$label ($count)' : label;

    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xs),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ChoiceChip(
              key: const Key('nsfw_filter_all'),
              label: Text(withCount(zh ? '全部' : 'All', _facets.totalItems)),
              selected: allSelected,
              onSelected: (_) => _clearAllFilters(),
            ),
            const SizedBox(width: FiraSpacing.xs),
            FilterChip(
              key: const Key('nsfw_filter_subtitled'),
              label: Text(withCount(zh ? '中字 (-C)' : 'Subtitled (-C)', _facets.subtitledCount)),
              selected: _subtitledOnly,
              onSelected: (v) {
                setState(() => _subtitledOnly = v);
                unawaited(_loadVaultData());
              },
            ),
            const SizedBox(width: FiraSpacing.xs),
            FilterChip(
              key: const Key('nsfw_filter_uncensored'),
              label: Text(withCount(zh ? '无码 (-U)' : 'Uncensored (-U)', _facets.uncensoredCount)),
              selected: _uncensoredOnly,
              onSelected: (v) {
                setState(() => _uncensoredOnly = v);
                unawaited(_loadVaultData());
              },
            ),
            const SizedBox(width: FiraSpacing.xs),
            FilterChip(
              key: const Key('nsfw_filter_ova'),
              label: Text(withCount('OVA', _facets.ovaCount)),
              selected: _selectedKind == 'ova',
              onSelected: (v) {
                setState(() => _selectedKind = v ? 'ova' : null);
                unawaited(_loadVaultData());
              },
            ),
            if (_hasActiveFilters) ...[
              const SizedBox(width: FiraSpacing.xs),
              ActionChip(
                key: const Key('nsfw_filter_clear'),
                avatar: const Icon(Icons.close_rounded, size: 15),
                label: Text(zh ? '清除筛选' : 'Clear'),
                onPressed: _clearAllFilters,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFacetRows(double gutter, bool zh) {
    final rows = <(String, String, List<FiraNsfwFacetCount>, String?, String, ValueChanged<String>)>[
      if (_facets.actors.isNotEmpty)
        ('nsfw_facets_actors', zh ? '演员' : 'Performers', _facets.actors, _selectedActor, 'nsfw_actor_pill_', (name) {
          setState(() => _selectedActor = _selectedActor == name ? null : name);
          unawaited(_loadVaultData());
        }),
      if (_facets.studios.isNotEmpty)
        ('nsfw_facets_studios', zh ? '片商 / 厂牌' : 'Studios / Makers', _facets.studios, _selectedStudio, 'nsfw_studio_pill_', (name) {
          setState(() => _selectedStudio = _selectedStudio == name ? null : name);
          unawaited(_loadVaultData());
        }),
      if (_facets.series.isNotEmpty)
        ('nsfw_facets_series', zh ? '系列' : 'Series', _facets.series, _selectedSeries, 'nsfw_series_pill_', (name) {
          setState(() => _selectedSeries = _selectedSeries == name ? null : name);
          unawaited(_loadVaultData());
        }),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final r in rows)
            _FacetPillStrip(
              key: Key(r.$1),
              label: r.$2,
              entries: r.$3,
              selectedName: r.$4,
              pillKeyPrefix: r.$5,
              onSelect: r.$6,
            ),
        ],
      ),
    );
  }

  Widget _buildGridArea(double gutter, int columns, bool zh) {
    if (_loadingData && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null && _items.isEmpty) {
      return FiraEmptyState(
        pose: FiraMascotPose.shocked,
        title: zh ? '加载失败' : 'Failed to Load Vault',
        body: _loadError,
        primaryAction: OutlinedButton(
          onPressed: () => unawaited(_loadVaultData(includeFacets: true)),
          child: Text(zh ? '重试' : 'Retry'),
        ),
      );
    }
    if (_items.isEmpty) {
      return FiraEmptyState(
        key: const Key('nsfw_vault_empty_view'),
        pose: _hasActiveFilters
            ? FiraMascotPose.thinking
            : FiraMascotPose.sleeping,
        title: _hasActiveFilters
            ? (zh ? '没有匹配的隐私项目' : 'No Matching Vault Items')
            : (zh ? '隐私片库为空' : 'Private Vault is Empty'),
        body: _hasActiveFilters
            ? (zh
                  ? '尝试调整番号搜索词或清除筛选条件。'
                  : 'Try a different release code or clear active filters.')
            : (zh
                  ? '将本地目录或单个影片标记为隐私项目后，它们将仅显示于此隔离视图。'
                  : 'Mark a local source or individual item as private to keep it isolated here.'),
        primaryAction: _hasActiveFilters
            ? FilledButton.icon(
                onPressed: _clearAllFilters,
                icon: const Icon(Icons.filter_alt_off_rounded, size: 17),
                label: Text(zh ? '清除筛选' : 'Clear Filters'),
              )
            : null,
      );
    }

    return GridView.builder(
      key: const Key('nsfw_vault_grid'),
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.sm,
        gutter,
        FiraSpacing.xxl,
      ),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        childAspectRatio: 0.54,
        mainAxisSpacing: FiraSpacing.lg,
        crossAxisSpacing: FiraSpacing.md,
      ),
      itemCount: _items.length,
      itemBuilder: (context, index) {
        final entry = _items[index];
        return _NsfwVaultPosterCard(
          key: Key('nsfw_vault_card_${entry.item.id}'),
          entry: entry,
          blurThumbnail: _blurThumbnails,
          onTap: () => unawaited(_openDetail(entry)),
          onOpenActions: () => unawaited(_openItemActions(entry)),
        );
      },
    );
  }
}

class _FacetPillStrip extends StatelessWidget {
  const _FacetPillStrip({
    super.key,
    required this.label,
    required this.entries,
    required this.selectedName,
    required this.pillKeyPrefix,
    required this.onSelect,
  });

  final String label;
  final List<FiraNsfwFacetCount> entries;
  final String? selectedName;
  final String pillKeyPrefix;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(top: FiraSpacing.xs),
      child: Row(
        children: [
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < entries.length; i++) ...[
                    if (i > 0) const SizedBox(width: FiraSpacing.xs),
                    ChoiceChip(
                      key: Key('$pillKeyPrefix${entries[i].name}'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text('${entries[i].name} (${entries[i].count})'),
                      selected: selectedName == entries[i].name,
                      onSelected: (_) => onSelect(entries[i].name),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NsfwVaultPosterCard extends StatelessWidget {
  const _NsfwVaultPosterCard({
    super.key,
    required this.entry,
    required this.blurThumbnail,
    required this.onTap,
    required this.onOpenActions,
  });

  final FiraNsfwMediaItem entry;
  final bool blurThumbnail;
  final VoidCallback onTap;
  final VoidCallback onOpenActions;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final item = entry.item;

    final tags = <String>[
      if (entry.releaseCode != null && entry.releaseCode!.trim().isNotEmpty)
        entry.releaseCode!.trim(),
      if (entry.subtitledC) '-C',
      if (entry.uncensoredU) '-U',
      if (entry.subkind.toLowerCase() == 'ova') 'OVA',
    ];

    final subtitleParts = <String>[
      if (entry.studioName != null && entry.studioName!.trim().isNotEmpty)
        entry.studioName!.trim(),
      if (entry.actors.isNotEmpty) entry.actors.first,
      if (item.year != null) '${item.year}',
    ];

    Widget artwork = _VaultPosterArtwork(
      path: item.posterPath ?? item.backdropPath,
      fallbackLabel: entry.releaseCode ?? item.title,
    );

    if (blurThumbnail) {
      artwork = ImageFiltered(
        key: Key('nsfw_vault_blur_layer_${item.id}'),
        imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: artwork,
      );
    }

    return Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          onTap();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.contextMenu) {
          onOpenActions();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onOpenActions,
        onSecondaryTapUp: (_) => onOpenActions(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    artwork,
                    if (blurThumbnail)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(FiraSpacing.sm),
                          decoration: BoxDecoration(
                            color: FiraPalette.oledBackground.withValues(alpha: 0.62),
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.hairlineBorder),
                          ),
                          child: const Icon(
                            Icons.visibility_off_outlined,
                            size: 18,
                            color: FiraPalette.cinemaWhiteButton,
                          ),
                        ),
                      ),
                    Positioned(
                      top: FiraSpacing.xs,
                      right: FiraSpacing.xs,
                      child: Material(
                        color: FiraPalette.oledBackground.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(FiraRadius.tag),
                        child: InkWell(
                          key: Key('nsfw_vault_card_menu_${item.id}'),
                          borderRadius: BorderRadius.circular(FiraRadius.tag),
                          onTap: onOpenActions,
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(
                              Icons.more_horiz_rounded,
                              size: 16,
                              color: FiraPalette.cinemaWhiteButton,
                            ),
                          ),
                        ),
                      ),
                    ),
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
                          border: Border.all(color: colors.hairlineBorder, width: 0.75),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.xs + 2),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [for (final tag in tags.take(3)) FiraMetaTag(label: tag)],
              ),
            ],
            const SizedBox(height: FiraSpacing.xs),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            if (subtitleParts.isNotEmpty)
              Text(
                subtitleParts.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

class _VaultPosterArtwork extends StatelessWidget {
  const _VaultPosterArtwork({required this.path, required this.fallbackLabel});

  final String? path;
  final String fallbackLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final trimmed = path?.trim() ?? '';

    Widget fallback() => ColoredBox(
      color: colors.surfaceVariant,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.movie_outlined, size: 28, color: colors.onSurfaceVariant),
              const SizedBox(height: FiraSpacing.xs),
              Text(
                fallbackLabel,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (trimmed.isEmpty) return fallback();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(trimmed, fit: BoxFit.cover, cacheWidth: 420, errorBuilder: (_, _, _) => fallback());
    }
    return Image.file(File(trimmed), fit: BoxFit.cover, cacheWidth: 420, errorBuilder: (_, _, _) => fallback());
  }
}
