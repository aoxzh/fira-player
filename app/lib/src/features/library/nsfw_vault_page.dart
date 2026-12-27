// Isolated NSFW Hub (Peach-Mitao Online Hub + Private Vault) with in-memory
// session lock, Shift+L panic lock, auto-lock on background lifecycle, discreet
// blur toggle, release-code search, facets, and local cover cropping.

import 'dart:async';

import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_mascot.dart';
import '../nsfw/nsfw_l10n.dart';
import '../nsfw/nsfw_online_panel.dart';
import '../nsfw/nsfw_sources_sheet.dart';
import '../nsfw/nsfw_ux_l10n.dart';
import '../nsfw/nsfw_vault_import_sheet.dart';
import '../nsfw/nsfw_vault_sources_store.dart';
import '../nsfw/nsfw_vault_widgets.dart';
import 'media_detail_page.dart';
import 'nsfw_pin_dialog.dart';

/// Active mode inside the unlocked NSFW space.
enum NsfwHubMode { online, vault }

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

/// Unified NSFW Hub & Private Vault page.
///
/// - Defaults to locked in-memory on every open (`_unlocked == false`).
/// - Automatically locks whenever the app enters `paused` or `hidden`.
/// - Queries ZERO NSFW items or facets while disabled or locked.
/// - Hosts two cleanly separated modes once unlocked:
///   1. **Online NSFW** (Kazumi-style multi-source streaming with isolated rules/history)
///   2. **Private Vault** (local private library with release-code search & facets)
class NsfwVaultPage extends ConsumerStatefulWidget {
  const NsfwVaultPage({
    super.key,
    this.embeddedInShell = false,
    this.initialMode,
    this.pickLocalDirectoryOverride,
    this.pickRemoteFolderOverride,
  });

  /// True when hosted as a top-level tab inside `FiraAppShell` (omits the
  /// redundant back button and defaults to Online NSFW).
  final bool embeddedInShell;

  /// Optional starting mode once unlocked (defaults to [NsfwHubMode.online]
  /// when [embeddedInShell] is true, and [NsfwHubMode.vault] when pushed as a
  /// standalone Private Vault route).
  final NsfwHubMode? initialMode;
  final VaultLocalDirectoryPicker? pickLocalDirectoryOverride;
  final VaultRemoteFolderPicker? pickRemoteFolderOverride;

  @override
  ConsumerState<NsfwVaultPage> createState() => _NsfwVaultPageState();
}

class _NsfwVaultPageState extends ConsumerState<NsfwVaultPage>
    with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();

  bool _unlocked = false;
  bool _blurInitialized = false;
  bool _blurThumbnails = true;
  late NsfwHubMode _activeMode;
  bool _vaultLoadedInSession = false;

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
  bool _rescanningFolders = false;
  String? _loadError;
  List<FiraNsfwMediaItem> _items = const [];
  FiraNsfwFacets _facets = const FiraNsfwFacets();
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _activeMode =
        widget.initialMode ??
        (widget.embeddedInShell ? NsfwHubMode.online : NsfwHubMode.vault);
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!mounted || !_unlocked || event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyL) return false;
    final hw = HardwareKeyboard.instance;
    if (!hw.isShiftPressed ||
        hw.isControlPressed ||
        hw.isAltPressed ||
        hw.isMetaPressed) {
      return false;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final focusCtx = FocusManager.instance.primaryFocus?.context;
    if (focusCtx != null &&
        (focusCtx.widget is EditableText ||
            focusCtx.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return false;
    }
    _lockVault();
    return true;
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
    if (mounted && ref.read(nsfwVaultUnlockedProvider)) {
      ref.read(nsfwVaultUnlockedProvider.notifier).lock();
    }
    if (!_unlocked && _items.isEmpty) return;
    _loadGeneration++;
    _vaultLoadedInSession = false;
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
    ref.read(nsfwVaultUnlockedProvider.notifier).unlock();
    setState(() {
      _unlocked = true;
      _vaultLoadedInSession = false;
      if (!_blurInitialized) {
        _blurThumbnails = config.blurThumbnails;
        _blurInitialized = true;
      }
    });
    if (_activeMode == NsfwHubMode.vault) {
      _vaultLoadedInSession = true;
      await _loadVaultData(includeFacets: true);
      unawaited(_syncBoundVaultSources());
    }
  }

  void _switchMode(NsfwHubMode next) {
    if (_activeMode == next) return;
    setState(() => _activeMode = next);
    if (next == NsfwHubMode.vault && _unlocked && !_vaultLoadedInSession) {
      _vaultLoadedInSession = true;
      unawaited(_loadVaultData(includeFacets: true));
      unawaited(_syncBoundVaultSources());
    }
  }

  Future<void> _syncBoundVaultSources() async {
    if (!_unlocked) return;
    try {
      await ref
          .read(nsfwVaultBoundFoldersProvider.notifier)
          .syncFromCore(ref.read(firaCoreProvider));
    } catch (_) {}
  }

  Future<void> _openVaultImportSheet() async {
    final changed = await showNsfwVaultImportSheet(
      context,
      pickLocalDirectoryOverride: widget.pickLocalDirectoryOverride,
      pickRemoteFolderOverride: widget.pickRemoteFolderOverride,
    );
    if (changed && mounted && _unlocked) {
      await _loadVaultData(includeFacets: true);
    }
  }

  Future<void> _runBoundFolderOp(Future<String> Function(FiraCoreService core, NsfwUxL10n ux) op) async {
    if (_rescanningFolders) return;
    final ux = NsfwUxL10n.of(context);
    setState(() => _rescanningFolders = true);
    try {
      final msg = await op(ref.read(firaCoreProvider), ux);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      _showSnack(msg);
      await _loadVaultData(includeFacets: true);
    } catch (e) {
      _showSnack('$e');
    } finally {
      if (mounted) setState(() => _rescanningFolders = false);
    }
  }

  Future<void> _rescanBoundFolder(NsfwVaultBoundFolder folder) => _runBoundFolderOp((core, ux) async {
    final res = await ref.read(nsfwVaultBoundFoldersProvider.notifier).rescanFolder(core, folder);
    return ux.vaultRescannedSnack(res.folder.displayName, res.added, res.updated);
  });

  Future<void> _rescanAllBoundFolders() => _runBoundFolderOp((core, ux) async {
    final (added, updated) = await ref.read(nsfwVaultBoundFoldersProvider.notifier).rescanAll(core);
    return ux.vaultRescannedSnack(ux.vaultBoundFoldersLabel, added, updated);
  });

  Future<void> _unbindBoundFolder(NsfwVaultBoundFolder folder) => _runBoundFolderOp((core, ux) async {
    await ref.read(nsfwVaultBoundFoldersProvider.notifier).unbindFolder(core, folder.sourceId);
    return ux.vaultUnboundSnack(folder.displayName);
  });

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
    final l10n = AppLocalizations.of(context);
    final updated = await showNsfwPinDialog(
      context,
      mode: NsfwPinDialogMode.setPin,
      hasExistingPin: config.hasVaultPin,
    );
    if (updated == true && mounted) {
      ref.invalidate(nsfwPluginConfigProvider);
      unawaited(ref.read(officialNsfwPluginConfigProvider.notifier).refresh());
      _showSnack(l10n.nsfwVaultPinUpdatedSnack);
    }
  }

  Future<void> _cropCover(FiraNsfwMediaItem entry) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(firaCoreProvider).cropNsfwPosterFromFanart(entry.item.id);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      _showSnack(l10n.nsfwVaultCoverCroppedSnack);
      await _loadVaultData();
    } catch (e) {
      _showSnack(l10n.nsfwVaultCropFailedSnack('$e'));
    }
  }

  Future<void> _moveOutOfVault(FiraNsfwMediaItem entry) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(firaCoreProvider).setItemNsfw(entry.item.id, false);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      _showSnack(l10n.nsfwVaultMovedOutSnack);
      await _loadVaultData(includeFacets: true);
    } catch (e) {
      _showSnack(l10n.nsfwVaultActionFailedSnack('$e'));
    }
  }

  Future<void> _openItemActions(FiraNsfwMediaItem entry) async {
    final l10n = AppLocalizations.of(context);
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
              title: l10n.nsfwVaultCropCoverTitle,
              subtitle: l10n.nsfwVaultCropCoverSubtitle,
              onTap: () => Navigator.of(ctx).pop('crop'),
            ),
            FiraListRow(
              key: Key('nsfw_action_remove_vault_${entry.item.id}'),
              icon: Icons.drive_file_move_outlined,
              title: l10n.nsfwVaultMoveOutTitle,
              subtitle: l10n.nsfwVaultMoveOutSubtitle,
              onTap: () => Navigator.of(ctx).pop('remove'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
          child: Text(l10n.connectClose),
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
    ref.listen<bool>(nsfwVaultUnlockedProvider, (prev, next) {
      if (!next && _unlocked) {
        _lockVault();
      }
    });
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final configAsync = ref.watch(nsfwPluginConfigProvider);
    final vaultTitle = l10n.nsfwVaultTitle;

    return Scaffold(
      body: SafeArea(
        child: configAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => _buildDisabledBody(context, gutter, vaultTitle, l10n),
          data: (config) {
            if (!config.enabled) return _buildDisabledBody(context, gutter, vaultTitle, l10n);
            if (!_unlocked) return _buildLockedBody(context, gutter, vaultTitle, config, l10n);
            return _buildUnlockedBody(context, adaptive, gutter, vaultTitle, config, l10n);
          },
        ),
      ),
    );
  }

  Widget? _buildBackButton(BuildContext context, AppLocalizations l10n) {
    if (widget.embeddedInShell) return null;
    return IconButton(
      key: const Key('nsfw_vault_back_btn'),
      tooltip: l10n.nsfwVaultBackTooltip,
      onPressed: () => Navigator.of(context).maybePop(),
      icon: const Icon(Icons.arrow_back_rounded),
    );
  }

  Widget _buildDisabledBody(
    BuildContext context,
    double gutter,
    String vaultTitle,
    AppLocalizations l10n,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FiraPageHeader(
        title: vaultTitle,
        leading: _buildBackButton(context, l10n),
        padding: EdgeInsets.fromLTRB(
          gutter,
          FiraSpacing.lg,
          gutter,
          FiraSpacing.sm,
        ),
      ),
      Expanded(
        child: FiraEmptyState(
          key: const Key('nsfw_vault_disabled_view'),
          pose: FiraMascotPose.sleeping,
          title: l10n.nsfwVaultDisabledTitle,
          body: l10n.nsfwVaultDisabledBody,
          primaryAction: widget.embeddedInShell
              ? null
              : OutlinedButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(l10n.nsfwVaultBackToLibrary),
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
    AppLocalizations l10n,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FiraPageHeader(
          title: vaultTitle,
          leading: _buildBackButton(context, l10n),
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
                        l10n.nsfwVaultLockedTitle,
                        textAlign: TextAlign.center,
                        style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      Text(
                        config.hasVaultPin
                            ? l10n.nsfwVaultLockedPinBody
                            : l10n.nsfwVaultLockedNoPinBody,
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
                      ),
                      const SizedBox(height: FiraSpacing.xl),
                      FilledButton.icon(
                        key: const Key('nsfw_vault_unlock_btn'),
                        onPressed: () => unawaited(_unlockVault(config)),
                        icon: Icon(config.hasVaultPin ? Icons.pin_outlined : Icons.lock_open_rounded, size: 18),
                        label: Text(l10n.nsfwVaultUnlockBtn),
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
    AppLocalizations l10n,
  ) {
    final colors = context.firaColors;
    final columns = _resolveColumns(adaptive);
    final subtitle = _facets.totalItems > 0
        ? l10n.nsfwVaultItemCount(_facets.totalItems)
        : l10n.nsfwVaultUnlockedSession;
    final sortOptions = <(String, String)>[
      ('added_desc', l10n.nsfwVaultSortRecentlyAdded),
      ('release_code_asc', l10n.nsfwVaultSortReleaseCode),
      ('title_asc', l10n.nsfwVaultSortTitle),
      ('year_desc', l10n.nsfwVaultSortYear),
      ('rating_desc', l10n.nsfwVaultSortRating),
    ];

    final nl = NsfwL10n.of(context);
    final listBottomPadding = widget.embeddedInShell
        ? adaptive.shellBottomClearanceFor(context)
        : FiraSpacing.xxxl + MediaQuery.paddingOf(context).bottom;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FiraPageHeader(
          title: vaultTitle,
          subtitle: subtitle,
          leading: _buildBackButton(context, l10n),
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.lg,
            gutter,
            FiraSpacing.sm,
          ),
          actions: [
            IconButton(
              key: const Key('nsfw_vault_blur_btn'),
              tooltip: _blurThumbnails
                  ? l10n.nsfwVaultBlurTooltipOn
                  : l10n.nsfwVaultBlurTooltipOff,
              onPressed: () =>
                  setState(() => _blurThumbnails = !_blurThumbnails),
              icon: Icon(
                _blurThumbnails
                    ? Icons.blur_on_rounded
                    : Icons.blur_off_rounded,
                size: 20,
              ),
            ),
            Tooltip(
              message: adaptive.isCompact
                  ? l10n.nsfwVaultLockBtn
                  : '${l10n.nsfwVaultLockBtn} (Shift+L)',
              child: FilledButton.tonalIcon(
                key: const Key('nsfw_vault_lock_btn'),
                onPressed: _lockVault,
                icon: const Icon(Icons.lock_outline_rounded, size: 17),
                label: Text(l10n.nsfwVaultLockBtn),
              ),
            ),
            PopupMenuButton<String>(
              key: const Key('nsfw_vault_overflow_btn'),
              icon: const Icon(Icons.more_horiz_rounded, size: 20),
              onSelected: (value) {
                if (value == 'pin') unawaited(_openPinSettings(config));
                if (value == 'sources') unawaited(showNsfwSourcesSheet(context));
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  key: const Key('nsfw_vault_pin_btn'),
                  value: 'pin',
                  child: Row(
                    children: [
                      Icon(
                        config.hasVaultPin
                            ? Icons.verified_user_outlined
                            : Icons.pin_outlined,
                        size: 18,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Text(
                        config.hasVaultPin
                            ? l10n.nsfwPinChangeTitle
                            : l10n.nsfwPinSetTitle,
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  key: const Key('nsfw_vault_manage_sources_item'),
                  value: 'sources',
                  child: Row(
                    children: [
                      const Icon(Icons.dns_outlined, size: 18),
                      const SizedBox(width: FiraSpacing.sm),
                      Text(nl.manageSourcesSheetTitle),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.md),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<NsfwHubMode>(
              key: const Key('nsfw_hub_mode_switcher'),
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              segments: [
                ButtonSegment(
                  value: NsfwHubMode.online,
                  icon: const Icon(Icons.public_rounded, size: 16),
                  label: Text(
                    l10n.nsfwHubModeOnline,
                    key: const Key('nsfw_hub_tab_online'),
                  ),
                ),
                ButtonSegment(
                  value: NsfwHubMode.vault,
                  icon: const Icon(Icons.folder_special_outlined, size: 16),
                  label: Text(
                    l10n.nsfwHubModeVault,
                    key: const Key('nsfw_hub_tab_vault'),
                  ),
                ),
              ],
              selected: {_activeMode},
              onSelectionChanged: (next) => _switchMode(next.first),
            ),
          ),
        ),
        if (_activeMode == NsfwHubMode.online)
          Expanded(
            child: NsfwOnlinePanel(
              blurThumbnails: _blurThumbnails,
              gutter: gutter,
              bottomPadding: listBottomPadding,
            ),
          )
        else ...[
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
                      hintText: l10n.nsfwVaultSearchHint,
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              key: const Key('nsfw_vault_search_clear_btn'),
                              tooltip: l10n.commonClear,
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
                FilledButton.tonalIcon(
                  key: const Key('nsfw_vault_import_sources_btn'),
                  onPressed: () => unawaited(_openVaultImportSheet()),
                  icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                  label: Text(NsfwUxL10n.of(context).vaultImportMediaBtn),
                ),
                const SizedBox(width: FiraSpacing.xs),
                PopupMenuButton<String>(
                  key: const Key('nsfw_vault_sort_btn'),
                  tooltip: l10n.nsfwVaultSortTooltip,
                  onSelected: (next) {
                    setState(() => _sortBy = next);
                    unawaited(_loadVaultData());
                  },
                  itemBuilder: (_) => [
                    for (final s in sortOptions)
                      PopupMenuItem(value: s.$1, child: Text(s.$2)),
                  ],
                  icon: Icon(
                    Icons.sort_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          NsfwVaultBoundSourcesBar(
            folders: ref.watch(nsfwVaultBoundFoldersProvider),
            gutter: gutter,
            rescanning: _rescanningFolders,
            onRescanFolder: (f) => unawaited(_rescanBoundFolder(f)),
            onRescanAll: () => unawaited(_rescanAllBoundFolders()),
            onUnbindFolder: (f) => unawaited(_unbindBoundFolder(f)),
          ),
          _buildFilterBar(gutter, l10n),
          _buildFacetRows(gutter, l10n),
          Expanded(
            child: _buildGridArea(gutter, columns, l10n, listBottomPadding),
          ),
        ],
      ],
    );
  }

  Widget _buildFilterBar(double gutter, AppLocalizations l10n) {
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
              label: Text(withCount(l10n.workbenchFilterAll, _facets.totalItems)),
              selected: allSelected,
              onSelected: (_) => _clearAllFilters(),
            ),
            const SizedBox(width: FiraSpacing.xs),
            FilterChip(
              key: const Key('nsfw_filter_subtitled'),
              label: Text(withCount(l10n.nsfwVaultFilterSubtitled, _facets.subtitledCount)),
              selected: _subtitledOnly,
              onSelected: (v) {
                setState(() => _subtitledOnly = v);
                unawaited(_loadVaultData());
              },
            ),
            const SizedBox(width: FiraSpacing.xs),
            FilterChip(
              key: const Key('nsfw_filter_uncensored'),
              label: Text(withCount(l10n.nsfwVaultFilterUncensored, _facets.uncensoredCount)),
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
                label: Text(l10n.nsfwVaultFilterClear),
                onPressed: _clearAllFilters,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFacetRows(double gutter, AppLocalizations l10n) {
    final rows = <(String, String, List<FiraNsfwFacetCount>, String?, String, ValueChanged<String>)>[
      if (_facets.actors.isNotEmpty)
        ('nsfw_facets_actors', l10n.nsfwVaultFacetPerformers, _facets.actors, _selectedActor, 'nsfw_actor_pill_', (name) {
          setState(() => _selectedActor = _selectedActor == name ? null : name);
          unawaited(_loadVaultData());
        }),
      if (_facets.studios.isNotEmpty)
        ('nsfw_facets_studios', l10n.nsfwVaultFacetStudios, _facets.studios, _selectedStudio, 'nsfw_studio_pill_', (name) {
          setState(() => _selectedStudio = _selectedStudio == name ? null : name);
          unawaited(_loadVaultData());
        }),
      if (_facets.series.isNotEmpty)
        ('nsfw_facets_series', l10n.nsfwVaultFacetSeries, _facets.series, _selectedSeries, 'nsfw_series_pill_', (name) {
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
            NsfwFacetPillStrip(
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

  Widget _buildGridArea(
    double gutter,
    int columns,
    AppLocalizations l10n,
    double bottomPadding,
  ) {
    if (_loadingData && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null && _items.isEmpty) {
      return FiraEmptyState(
        pose: FiraMascotPose.shocked,
        title: l10n.nsfwVaultLoadFailed,
        body: _loadError,
        primaryAction: OutlinedButton(
          onPressed: () => unawaited(_loadVaultData(includeFacets: true)),
          child: Text(l10n.nsfwVaultRetry),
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
            ? l10n.nsfwVaultEmptyFilteredTitle
            : l10n.nsfwVaultEmptyTitle,
        body: _hasActiveFilters
            ? l10n.nsfwVaultEmptyFilteredBody
            : l10n.nsfwVaultEmptyBody,
        primaryAction: _hasActiveFilters
            ? FilledButton.icon(
                onPressed: _clearAllFilters,
                icon: const Icon(Icons.filter_alt_off_rounded, size: 17),
                label: Text(l10n.nsfwVaultClearFilters),
              )
            : FilledButton.icon(
                key: const Key('nsfw_vault_empty_import_btn'),
                onPressed: () => unawaited(_openVaultImportSheet()),
                icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                label: Text(NsfwUxL10n.of(context).vaultImportMediaBtn),
              ),
      );
    }

    return GridView.builder(
      key: const Key('nsfw_vault_grid'),
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.sm,
        gutter,
        bottomPadding,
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
        return NsfwVaultPosterCard(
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
