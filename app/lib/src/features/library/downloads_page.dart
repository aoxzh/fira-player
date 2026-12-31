// 离线缓存与下载管理页：
// - Downloads Queue（统一展示片库缓存 + 通用网页嗅探下载 + 可选 yt-download 任务；
//   支持搜索、排序、Failed 筛选、右键/长按文件操作与批量控制）
// - Web Sniffer（通用零规则网页视频嗅探与离线下载，独立于 NSFW 隔离空间）
// - yt-download（可选内置 yt-dlp 插件，仅开启且非 App Store 渠道可见）

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../bridge/fira_yt_download_rpc_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../anime/community_sources_consent.dart';
import '../downloads/downloads_l10n.dart';
import '../downloads/offline_web_download_manager.dart';
import '../downloads/web_sniffer_store.dart';
import '../downloads/web_sniffer_workspace.dart';
import '../downloads/yt_download_config_sheet.dart';
import '../downloads/yt_download_panel.dart';
import '../player/video_player_page.dart';
import 'downloads_queue_widgets.dart';
import 'downloads_storage_card.dart';

/// Top-level tabs inside [DownloadsPage]. Defaults to [DownloadsTab.queue].
enum DownloadsTab { queue, webSniffer, ytDownload }

/// Auto-download next N unwatched episodes preference (`offline.auto_download_count`).
final offlineAutoDownloadCountProvider =
    NotifierProvider<OfflineAutoDownloadCountNotifier, int>(
      OfflineAutoDownloadCountNotifier.new,
    );

class OfflineAutoDownloadCountNotifier extends Notifier<int> {
  static const String settingKey = 'offline.auto_download_count';
  static const List<int> allowedCounts = <int>[0, 1, 3, 5, 10];
  bool _loaded = false;

  @override
  int build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return 3;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(firaCoreProvider).getSetting(settingKey);
      final parsed = int.tryParse(saved?.trim() ?? '');
      if (parsed != null && allowedCounts.contains(parsed)) {
        state = parsed;
      }
    } catch (_) {}
  }

  Future<void> set(int count) async {
    final normalized = allowedCounts.contains(count) ? count : 3;
    state = normalized;
    try {
      await ref.read(firaCoreProvider).setSetting(settingKey, '$normalized');
    } catch (_) {}
  }
}

/// Auto-clean watched offline downloads toggle (`offline.auto_clean_watched`).
final offlineAutoCleanWatchedProvider =
    NotifierProvider<OfflineAutoCleanWatchedNotifier, bool>(
      OfflineAutoCleanWatchedNotifier.new,
    );

class OfflineAutoCleanWatchedNotifier extends Notifier<bool> {
  static const String settingKey = 'offline.auto_clean_watched';
  bool _loaded = false;

  @override
  bool build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return false;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(firaCoreProvider).getSetting(settingKey);
      if (saved == 'true' || saved == '1') {
        state = true;
      } else if (saved == 'false' || saved == '0') {
        state = false;
      }
    } catch (_) {}
  }

  Future<void> set(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(settingKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }
}

bool isWifiOnlyMeteredError(String? error) =>
    error != null && error.toLowerCase().contains('wifi_only_metered');

bool isSourceChangedError(String? error) =>
    error != null && error.toLowerCase().contains('source_changed');

enum _DownloadFilter { all, active, failed, completed }

enum _DownloadSortMode { default_, title, newest, largest }

class _UnifiedDownloadEntry {
  const _UnifiedDownloadEntry({
    required this.title,
    required this.timestamp,
    required this.sizeBytes,
    required this.isActive,
    required this.isPaused,
    required this.isFailed,
    required this.isCompleted,
    this.libraryItem,
    this.webTask,
    this.ytTask,
  });

  final String title;
  final int timestamp;
  final int sizeBytes;
  final bool isActive;
  final bool isPaused;
  final bool isFailed;
  final bool isCompleted;
  final FiraOfflineDownload? libraryItem;
  final WebDownloadTask? webTask;
  final FiraYtDownloadTask? ytTask;
}

class DownloadsPage extends ConsumerStatefulWidget {
  const DownloadsPage({
    super.key,
    this.initialTab = DownloadsTab.queue,
    this.initialUrl,
  });

  final DownloadsTab initialTab;
  final String? initialUrl;

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _pollTimer;
  late DownloadsTab _activeTab;
  String? _snifferSeedUrl;
  bool _cleaningWatched = false;
  bool _bulkBusy = false;
  bool _searchVisible = false;
  String _searchQuery = '';
  _DownloadFilter _filter = _DownloadFilter.all;
  _DownloadSortMode _sortMode = _DownloadSortMode.default_;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _snifferSeedUrl = widget.initialUrl;
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final list = ref.read(offlineDownloadsProvider).asData?.value;
      if (list != null && list.any((d) => d.isActive)) {
        ref.invalidate(offlineDownloadsProvider);
        ref.invalidate(offlineStorageProvider);
      }
      if (ref.read(officialYtDownloadPluginProvider) &&
          !ref.read(communityAppStoreChannelProvider)) {
        final ytList = ref.read(ytDownloadTasksProvider).asData?.value;
        if (ytList != null && ytList.any((t) => t.isActive)) {
          ref.invalidate(ytDownloadTasksProvider);
        }
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    ref.invalidate(offlineDownloadsProvider);
    ref.invalidate(offlineStorageProvider);
    if (ref.read(officialYtDownloadPluginProvider) &&
        !ref.read(communityAppStoreChannelProvider)) {
      ref.invalidate(ytDownloadTasksProvider);
      ref.invalidate(ytDownloadStatusProvider);
    }
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _autoCleanWatched() async {
    if (_cleaningWatched) return;
    setState(() => _cleaningWatched = true);
    final l10n = AppLocalizations.of(context);
    try {
      final cleanedIds = await ref
          .read(firaCoreProvider)
          .autoCleanWatchedDownloads();
      _refresh();
      if (!mounted) return;
      _snack(
        cleanedIds.isEmpty
            ? l10n.downloadsNoWatchedToClean
            : l10n.downloadsCleanedCount(cleanedIds.length),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _cleaningWatched = false);
    }
  }

  Future<void> _playOffline(FiraOfflineDownload item) async {
    final core = ref.read(firaCoreProvider);
    final target = await core.resolvePlayback(item.itemId);
    if (!mounted || target == null) return;
    var effectiveProfileId =
        target.profileId ??
        ref.read(activeFamilyProfileProvider).asData?.value.id;
    if (effectiveProfileId == null) {
      try {
        effectiveProfileId = (await core.getActiveProfile()).id;
      } catch (_) {}
    }
    if (!mounted) return;
    final scopedTarget = target.profileId != null
        ? target
        : target.copyWith(profileId: effectiveProfileId);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(target: scopedTarget),
      ),
    );
  }

  Future<void> _playWebDownload(WebDownloadTask task) async {
    final target = OfflineWebDownloadManager.buildOfflinePlaybackTarget(task);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(target: target)),
    );
  }

  Future<void> _playYtDownload(FiraYtDownloadTask task) async {
    final target = task.toPlaybackTarget();
    if (target == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(target: target)),
    );
  }

  Future<void> _runItemAction(
    Future<void> Function() op, {
    bool mapMetered = false,
  }) async {
    final l10n = AppLocalizations.of(context);
    try {
      await op();
      _refresh();
    } catch (e) {
      final errText = '$e';
      _snack(
        mapMetered && isWifiOnlyMeteredError(errText)
            ? l10n.downloadsMeteredResumeBlocked
            : errText,
      );
    }
  }

  Future<void> _pauseDownload(FiraOfflineDownload item) =>
      _runItemAction(() => ref.read(firaCoreProvider).offlinePause(item.itemId));

  Future<void> _resumeDownload(FiraOfflineDownload item) => _runItemAction(
    () => ref.read(firaCoreProvider).offlineResume(item.itemId),
    mapMetered: true,
  );

  Future<void> _cancelLibraryDownload(FiraOfflineDownload item) => _runItemAction(
    () => ref.read(firaCoreProvider).offlineCancel(item.itemId),
  );

  Future<void> _removeLibraryDownload(FiraOfflineDownload item) => _runItemAction(
    () => ref.read(firaCoreProvider).offlineRemove(item.itemId),
  );

  Future<void> _cancelYtDownload(FiraYtDownloadTask task) =>
      _runItemAction(() => ref.read(firaCoreProvider).ytDownloadCancel(task.id));

  Future<void> _retryYtDownload(FiraYtDownloadTask task) => _runItemAction(
    () => ref.read(firaCoreProvider).ytDownloadRetry(task.id),
    mapMetered: true,
  );

  Future<void> _removeYtDownload(FiraYtDownloadTask task) =>
      _runItemAction(() => ref.read(firaCoreProvider).ytDownloadRemove(task.id));

  Future<void> _runUnifiedBulk({
    required List<FiraOfflineDownload> libraryTargets,
    required List<WebDownloadTask> webTargets,
    required List<FiraYtDownloadTask> ytTargets,
    Future<void> Function(FiraCoreService core, FiraOfflineDownload d)?
    libraryOp,
    Future<void> Function(OfflineWebDownloadManager mgr, WebDownloadTask t)?
    webOp,
    Future<void> Function(FiraCoreService core, FiraYtDownloadTask t)? ytOp,
    required String Function(AppLocalizations l10n, int count) successMsg,
  }) async {
    if (_bulkBusy) return;
    final l10n = AppLocalizations.of(context);
    final total =
        (libraryOp != null ? libraryTargets.length : 0) +
        (webOp != null ? webTargets.length : 0) +
        (ytOp != null ? ytTargets.length : 0);
    if (total == 0) {
      _snack(l10n.downloadsBulkNoneAffected);
      return;
    }
    setState(() => _bulkBusy = true);
    var succeeded = 0;
    String? firstError;
    try {
      final core = ref.read(firaCoreProvider);
      final webMgr = ref.read(offlineWebDownloadManagerProvider.notifier);
      if (libraryOp != null) {
        for (final item in libraryTargets) {
          try {
            await libraryOp(core, item);
            succeeded++;
          } catch (e) {
            firstError ??= '$e';
          }
        }
      }
      if (webOp != null) {
        for (final t in webTargets) {
          try {
            await webOp(webMgr, t);
            succeeded++;
          } catch (e) {
            firstError ??= '$e';
          }
        }
      }
      if (ytOp != null) {
        for (final t in ytTargets) {
          try {
            await ytOp(core, t);
            succeeded++;
          } catch (e) {
            firstError ??= '$e';
          }
        }
      }
      _refresh();
      if (!mounted) return;
      if (succeeded > 0) {
        _snack(successMsg(l10n, succeeded));
      } else if (firstError != null) {
        _snack(
          isWifiOnlyMeteredError(firstError)
              ? l10n.downloadsMeteredResumeBlocked
              : firstError,
        );
      } else {
        _snack(l10n.downloadsBulkNoneAffected);
      }
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  List<_UnifiedDownloadEntry> _buildUnifiedEntries(
    List<FiraOfflineDownload> libraryItems,
    List<WebDownloadTask> webTasks,
    List<FiraYtDownloadTask> ytTasks,
  ) {
    final entries = <_UnifiedDownloadEntry>[
      for (final d in libraryItems)
        _UnifiedDownloadEntry(
          title: d.title,
          timestamp: d.updatedAt,
          sizeBytes: d.bytesTotal > 0 ? d.bytesTotal : d.bytesDone,
          isActive: d.isActive,
          isPaused: d.isPaused,
          isFailed: d.status == 'failed' || d.status == 'cancelled',
          isCompleted: d.status == 'completed',
          libraryItem: d,
        ),
      for (final w in webTasks)
        _UnifiedDownloadEntry(
          title: w.title,
          timestamp: w.updatedAtMs,
          sizeBytes: w.totalBytes > 0 ? w.totalBytes : w.bytesReceived,
          isActive: w.isActive,
          isPaused: w.isPaused,
          isFailed: w.isFailed,
          isCompleted: w.isCompleted,
          webTask: w,
        ),
      for (final y in ytTasks)
        _UnifiedDownloadEntry(
          title: y.title,
          timestamp: y.updatedAt,
          sizeBytes: y.bytesTotal > 0 ? y.bytesTotal : y.bytesDone,
          isActive: y.isActive,
          isPaused: false,
          isFailed: y.isFailed,
          isCompleted: y.isCompleted,
          ytTask: y,
        ),
    ];

    final q = _searchQuery.trim().toLowerCase();
    final filtered = entries.where((e) {
      final matchesFilter = switch (_filter) {
        _DownloadFilter.all => true,
        _DownloadFilter.active => e.isActive || e.isPaused,
        _DownloadFilter.failed => e.isFailed,
        _DownloadFilter.completed => e.isCompleted,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;
      return e.title.toLowerCase().contains(q);
    }).toList();

    switch (_sortMode) {
      case _DownloadSortMode.default_:
        break;
      case _DownloadSortMode.title:
        filtered.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case _DownloadSortMode.newest:
        filtered.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      case _DownloadSortMode.largest:
        filtered.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    }
    return filtered;
  }

  Widget _buildTabsChips({
    required DownloadsL10n dlL10n,
    required DownloadsTab effectiveTab,
    required bool showYtTab,
  }) {
    return Wrap(
      key: const Key('downloads_tabs_bar'),
      spacing: FiraSpacing.xs,
      runSpacing: FiraSpacing.xs,
      children: [
        ChoiceChip(
          key: const Key('downloads_tab_queue'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          avatar: const Icon(Icons.download_done_rounded, size: 15),
          label: Text(dlL10n.tabQueue),
          selected: effectiveTab == DownloadsTab.queue,
          onSelected: (_) => setState(() => _activeTab = DownloadsTab.queue),
        ),
        ChoiceChip(
          key: const Key('downloads_tab_web_sniffer'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          avatar: const Icon(Icons.radar_rounded, size: 15),
          label: Text(dlL10n.tabWebSniffer),
          selected: effectiveTab == DownloadsTab.webSniffer,
          onSelected: (_) =>
              setState(() => _activeTab = DownloadsTab.webSniffer),
        ),
        if (showYtTab)
          ChoiceChip(
            key: const Key('downloads_tab_yt_download'),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            avatar: const Icon(Icons.download_for_offline_outlined, size: 15),
            label: Text(dlL10n.tabYtDownload),
            selected: effectiveTab == DownloadsTab.ytDownload,
            onSelected: (_) =>
                setState(() => _activeTab = DownloadsTab.ytDownload),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final dlL10n = DownloadsL10n.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final canPop = Navigator.of(context).canPop();
    final bottomPad = MediaQuery.paddingOf(context).bottom + FiraSpacing.lg;
    final ytPluginEnabled = ref.watch(officialYtDownloadPluginProvider);
    final isAppStore = ref.watch(communityAppStoreChannelProvider);
    final showYtTab = ytPluginEnabled && !isAppStore;
    final inlineHeaderTabs =
        MediaQuery.sizeOf(context).width >= (showYtTab ? 840 : 720);
    final effectiveTab = (_activeTab == DownloadsTab.ytDownload && !showYtTab)
        ? DownloadsTab.queue
        : _activeTab;

    final webTasks = ref.watch(offlineWebDownloadManagerProvider);
    final ytTasks = showYtTab
        ? (ref.watch(ytDownloadTasksProvider).asData?.value ??
              const <FiraYtDownloadTask>[])
        : const <FiraYtDownloadTask>[];

    final tabsWidget = _buildTabsChips(
      dlL10n: dlL10n,
      effectiveTab: effectiveTab,
      showYtTab: showYtTab,
    );

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FiraPageHeader(
              leading: canPop
                  ? IconButton(
                      key: const Key('downloads_back_btn'),
                      tooltip: l10n.playerBack,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    )
                  : null,
              title: l10n.offlineTitle,
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.sm,
                gutter,
                FiraSpacing.xs,
              ),
              actions: [
                if (inlineHeaderTabs) tabsWidget,
                IconButton(
                  key: const Key('downloads_refresh_btn'),
                  tooltip: l10n.connectRefresh,
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            if (!inlineHeaderTabs)
              Padding(
                padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xs),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: tabsWidget,
                ),
              ),
            Expanded(
              child: switch (effectiveTab) {
                DownloadsTab.queue => _buildQueueBody(
                  context,
                  gutter: gutter,
                  bottomPad: bottomPad,
                  webTasks: webTasks,
                  ytTasks: ytTasks,
                ),
                DownloadsTab.webSniffer => WebSnifferWorkspace(
                  key: ValueKey('web_sniffer_${_snifferSeedUrl ?? ''}'),
                  gutter: gutter,
                  bottomPadding: bottomPad,
                  cookieJarProvider: offlineWebOriginCookieJarProvider,
                  storeProvider: offlineWebSnifferStoreProvider,
                  activeDownloadsCount: webTasks
                      .where((t) => t.isActive)
                      .length,
                  itemUidPrefix: 'webdl:',
                  keyPrefix: 'web_sniffer',
                  initialUrl: _snifferSeedUrl,
                  onSaveCandidate: (media, headers) async {
                    await ref
                        .read(offlineWebDownloadManagerProvider.notifier)
                        .enqueueSniffedMedia(media: media, headers: headers);
                  },
                ),
                DownloadsTab.ytDownload => YtDownloadPanel(
                  gutter: gutter,
                  bottomPadding: bottomPad,
                  initialUrl: _snifferSeedUrl,
                  onOpenConfig: () =>
                      unawaited(showYtDownloadConfigSheet(context)),
                  onFallbackToWebSniffer: (url) => setState(() {
                    _snifferSeedUrl = url.isEmpty ? null : url;
                    _activeTab = DownloadsTab.webSniffer;
                  }),
                ),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueBody(
    BuildContext context, {
    required double gutter,
    required double bottomPad,
    required List<WebDownloadTask> webTasks,
    required List<FiraYtDownloadTask> ytTasks,
  }) {
    final l10n = AppLocalizations.of(context);
    final dlL10n = DownloadsL10n.of(context);
    final listAsync = ref.watch(offlineDownloadsProvider);
    final libraryItems =
        listAsync.asData?.value ?? const <FiraOfflineDownload>[];
    final storage =
        ref.watch(offlineStorageProvider).asData?.value ??
        const FiraOfflineStorage();

    final libActive = libraryItems
        .where((d) => d.isActive)
        .toList(growable: false);
    final libPaused = libraryItems
        .where((d) => d.isPaused)
        .toList(growable: false);
    final libFailed = libraryItems
        .where((d) => d.status == 'failed' || d.status == 'cancelled')
        .toList(growable: false);
    final libCompleted = libraryItems
        .where((d) => d.status == 'completed')
        .toList(growable: false);

    final webActive = webTasks.where((t) => t.isActive).toList(growable: false);
    final webPaused = webTasks.where((t) => t.isPaused).toList(growable: false);
    final webFailed = webTasks.where((t) => t.isFailed).toList(growable: false);
    final webCompleted = webTasks
        .where((t) => t.isCompleted)
        .toList(growable: false);

    final ytActive = ytTasks.where((t) => t.isActive).toList(growable: false);
    final ytFailed = ytTasks.where((t) => t.isFailed).toList(growable: false);
    final ytCompleted = ytTasks
        .where((t) => t.isCompleted)
        .toList(growable: false);

    final totalCount = libraryItems.length + webTasks.length + ytTasks.length;
    final activeCount = libActive.length + webActive.length + ytActive.length;
    final pausedCount = libPaused.length + webPaused.length;
    final failedCount = libFailed.length + webFailed.length + ytFailed.length;
    final completedCount =
        libCompleted.length + webCompleted.length + ytCompleted.length;

    final webAndYtCompletedBytes =
        webCompleted.fold<int>(0, (sum, t) => sum + t.bytesReceived) +
        ytCompleted.fold<int>(0, (sum, t) => sum + t.bytesDone);
    final webAndYtCompletedCount = webCompleted.length + ytCompleted.length;

    final showSearchBar = _searchVisible || totalCount >= 8;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.xs,
              gutter,
              FiraSpacing.xs,
            ),
            child: DownloadsStorageCard(
              storage: storage,
              webAndYtCompletedBytes: webAndYtCompletedBytes,
              webAndYtCompletedCount: webAndYtCompletedCount,
              cleaningWatched: _cleaningWatched,
              onAutoCleanWatched: () => unawaited(_autoCleanWatched()),
              onQuotaChanged: (mb) async {
                await ref.read(firaCoreProvider).offlineSetQuotaMb(mb);
                _refresh();
              },
            ),
          ),
        ),
        if (showSearchBar)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xs),
              child: TextField(
                key: const Key('downloads_search_field'),
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: dlL10n.searchDownloadsHint,
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xs),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    key: const Key('downloads_filter_all'),
                    label: Text(l10n.libraryAll),
                    selected: _filter == _DownloadFilter.all,
                    onSelected: (_) =>
                        setState(() => _filter = _DownloadFilter.all),
                  ),
                  ChoiceChip(
                    key: const Key('downloads_filter_active'),
                    label: Text(l10n.downloadsFilterActive),
                    selected: _filter == _DownloadFilter.active,
                    onSelected: (_) =>
                        setState(() => _filter = _DownloadFilter.active),
                  ),
                  ChoiceChip(
                    key: const Key('downloads_filter_failed'),
                    label: Text(
                      failedCount > 0
                          ? '${dlL10n.filterFailed} ($failedCount)'
                          : dlL10n.filterFailed,
                    ),
                    selected: _filter == _DownloadFilter.failed,
                    onSelected: (_) =>
                        setState(() => _filter = _DownloadFilter.failed),
                  ),
                  ChoiceChip(
                    key: const Key('downloads_filter_completed'),
                    label: Text(l10n.downloadsFilterCompleted),
                    selected: _filter == _DownloadFilter.completed,
                    onSelected: (_) =>
                        setState(() => _filter = _DownloadFilter.completed),
                  ),
                  IconButton(
                    key: const Key('downloads_search_toggle_btn'),
                    tooltip: dlL10n.searchDownloadsHint,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    onPressed: () => setState(() {
                      _searchVisible = !_searchVisible;
                      if (!_searchVisible && _searchQuery.isNotEmpty) {
                        _searchCtrl.clear();
                        _searchQuery = '';
                      }
                    }),
                    icon: Icon(
                      _searchVisible
                          ? Icons.search_off_rounded
                          : Icons.search_rounded,
                      size: 19,
                    ),
                  ),
                  PopupMenuButton<_DownloadSortMode>(
                    key: const Key('downloads_sort_btn'),
                    tooltip: dlL10n.sortTooltip,
                    initialValue: _sortMode,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    icon: const Icon(Icons.sort_rounded, size: 19),
                    onSelected: (mode) => setState(() => _sortMode = mode),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        key: const Key('downloads_sort_default'),
                        value: _DownloadSortMode.default_,
                        child: Text(dlL10n.sortDefault),
                      ),
                      PopupMenuItem(
                        key: const Key('downloads_sort_title'),
                        value: _DownloadSortMode.title,
                        child: Text(dlL10n.sortTitle),
                      ),
                      PopupMenuItem(
                        key: const Key('downloads_sort_newest'),
                        value: _DownloadSortMode.newest,
                        child: Text(dlL10n.sortNewest),
                      ),
                      PopupMenuItem(
                        key: const Key('downloads_sort_largest'),
                        value: _DownloadSortMode.largest,
                        child: Text(dlL10n.sortLargest),
                      ),
                    ],
                  ),
                  if (totalCount > 0)
                    DownloadsBulkActionsBar(
                      activeCount: activeCount,
                      pausedCount: pausedCount,
                      failedCount: failedCount,
                      completedCount: completedCount,
                      busy: _bulkBusy,
                      onPauseAll: () => unawaited(
                        _runUnifiedBulk(
                          libraryTargets: libActive,
                          webTargets: webActive,
                          ytTargets: ytActive,
                          libraryOp: (core, d) => core.offlinePause(d.itemId),
                          webOp: (mgr, t) => mgr.pauseDownload(t.id),
                          ytOp: (core, t) => core.ytDownloadCancel(t.id),
                          successMsg: (l, n) => l.downloadsBulkPausedCount(n),
                        ),
                      ),
                      onResumeAll: () => unawaited(
                        _runUnifiedBulk(
                          libraryTargets: libPaused,
                          webTargets: webPaused,
                          ytTargets: const [],
                          libraryOp: (core, d) => core.offlineResume(d.itemId),
                          webOp: (mgr, t) => mgr.resumeDownload(t.id),
                          successMsg: (l, n) => l.downloadsBulkResumedCount(n),
                        ),
                      ),
                      onRetryFailed: () => unawaited(
                        _runUnifiedBulk(
                          libraryTargets: libFailed,
                          webTargets: webFailed,
                          ytTargets: ytFailed,
                          libraryOp: (core, d) => core.offlineResume(d.itemId),
                          webOp: (mgr, t) => mgr.resumeDownload(t.id),
                          ytOp: (core, t) => core.ytDownloadRetry(t.id),
                          successMsg: (l, n) => l.downloadsBulkRetriedCount(n),
                        ),
                      ),
                      onClearCompleted: () => unawaited(
                        _runUnifiedBulk(
                          libraryTargets: libCompleted,
                          webTargets: webCompleted,
                          ytTargets: ytCompleted,
                          libraryOp: (core, d) => core.offlineRemove(d.itemId),
                          webOp: (mgr, t) => mgr.deleteDownload(t.id),
                          ytOp: (core, t) => core.ytDownloadRemove(t.id),
                          successMsg: (l, n) => l.downloadsBulkClearedCount(n),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        ...listAsync.when(
          loading: () => const [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            ),
          ],
          error: (e, _) => [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: Text('$e')),
            ),
          ],
          data: (loadedItems) {
            final entries = _buildUnifiedEntries(
              loadedItems,
              webTasks,
              ytTasks,
            );
            if (entries.isEmpty) {
              return [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomPad),
                    child: FiraEmptyState(
                      key: ValueKey('dl_empty_${_filter.name}'),
                      pose: FiraMascotPose.happy,
                      title: _searchQuery.trim().isNotEmpty
                          ? dlL10n.noMatchingDownloads
                          : l10n.offlineEmpty,
                    ),
                  ),
                ),
              ];
            }
            return [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, 0, gutter, bottomPad),
                sliver: SliverList.separated(
                  key: ValueKey(
                    'dl_list_${_filter.name}_${_sortMode.name}_${entries.length}',
                  ),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: FiraSpacing.sm),
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    if (entry.libraryItem != null) {
                      final item = entry.libraryItem!;
                      return DownloadQueueItemCard(
                        item: item,
                        onPlay: () => unawaited(_playOffline(item)),
                        onPause: () => unawaited(_pauseDownload(item)),
                        onResume: () => unawaited(_resumeDownload(item)),
                        onCancel: () => unawaited(_cancelLibraryDownload(item)),
                        onRemove: () => unawaited(_removeLibraryDownload(item)),
                      );
                    }
                    if (entry.webTask != null) {
                      final task = entry.webTask!;
                      final mgr = ref.read(
                        offlineWebDownloadManagerProvider.notifier,
                      );
                      return WebDownloadTaskCard(
                        task: task,
                        onPlay: () => unawaited(_playWebDownload(task)),
                        onPause: () => unawaited(mgr.pauseDownload(task.id)),
                        onResume: () => unawaited(mgr.resumeDownload(task.id)),
                        onCancel: () => unawaited(mgr.cancelDownload(task.id)),
                        onDelete: () => unawaited(mgr.deleteDownload(task.id)),
                      );
                    }
                    final ytTask = entry.ytTask!;
                    return YtDownloadTaskCard(
                      task: ytTask,
                      onPlay: () => unawaited(_playYtDownload(ytTask)),
                      onCancel: () => unawaited(_cancelYtDownload(ytTask)),
                      onRetry: () => unawaited(_retryYtDownload(ytTask)),
                      onRemove: () => unawaited(_removeYtDownload(ytTask)),
                    );
                  },
                ),
              ),
            ];
          },
        ),
      ],
    );
  }
}
