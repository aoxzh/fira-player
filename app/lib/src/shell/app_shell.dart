// 2026 Liquid Glass + Android 16 响应式影院主外壳：
// - TV 10-Foot：保持 TvNavRail 遥控器导航不变；
// - Expanded+（>= 840dp）：FiraGlassSidebar 内嵌悬浮玻璃侧边栏（212dp / 68dp 可折叠）；
// - Medium（600–839dp 展开折叠屏 / 竖屏平板）：FiraMediumGlassRail 72dp 悬浮玻璃导航轨；
// - Compact（< 600dp 手机）：FiraFloatingNavBar 悬浮玻璃胶囊底栏 + 独立圆形 Search 球 + 滚动紧凑化。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/app_diagnostic_log.dart';
import '../bridge/fira_core_service.dart';
import '../bridge/fira_custom_library_bridge_ext.dart';
import '../bridge/fira_library_bridge_ext.dart';
import '../bridge/fira_nsfw_bridge_ext.dart';
import '../bridge/fira_official_plugins_provider.dart';
import '../bridge/task_progress_provider.dart';
import '../features/anime/community_sources_consent.dart';
import '../features/anime/online_anime_page.dart';
import '../features/cast/connect_pairing_host.dart';
import '../features/command_palette/command_palette.dart';
import '../features/discover/discover_page.dart';
import '../features/home/home_page.dart';
import '../features/iptv/iptv_page.dart';
import '../features/library/downloads_page.dart';
import '../features/library/library_page.dart';
import '../features/library/nsfw_vault_page.dart';
import '../features/player/player_features.dart';
import '../features/player/video_player_page.dart';
import '../features/plugins/plugin_l10n.dart';
import '../features/plugins/plugins_page.dart';
import '../features/podcasts/podcasts_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/app_update_dialog.dart';
import '../features/settings/app_updater.dart';
import '../features/settings/auto_sync_controller.dart';
import '../features/settings/settings_page.dart';
import '../features/sources/bluray_folder_opener.dart';
import '../features/sources/open_url_dialog.dart';
import '../features/sources/sources_page.dart';
import '../l10n/generated/app_localizations.dart';
import '../layout/adaptive_layout.dart';
import '../layout/tv_focus.dart';
import '../platform/file_drop.dart';
import '../platform/fira_deep_link.dart';
import '../widgets/fira_mascot.dart';
import '../widgets/fira_motion.dart';
import '../widgets/fira_task_progress_banner.dart';
import 'floating_nav_bar.dart';
import 'glass_sidebar.dart';
import 'profile_switcher_sheet.dart';

/// Tracks whether a top-level [FiraAppShell] is currently mounted so pushed
/// pages (such as `PluginsPage`) can jump straight to a shell tab.
final firaShellActiveProvider =
    NotifierProvider<FiraShellActiveNotifier, bool>(
      FiraShellActiveNotifier.new,
    );

class FiraShellActiveNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setActive(bool active) => state = active;
}

/// One-shot tab switch request consumed by [FiraAppShell].
final firaShellRequestedTabProvider =
    NotifierProvider<FiraShellRequestedTabNotifier, int?>(
      FiraShellRequestedTabNotifier.new,
    );

class FiraShellRequestedTabNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void requestTab(int index) => state = index;

  void clear() => state = null;
}

/// 桌面端友好滚动行为：允许 Windows/macOS/Linux 鼠标左键拖拽横向滚动影院海报货架。
class FiraDesktopScrollBehavior extends MaterialScrollBehavior {
  const FiraDesktopScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.unknown,
  };
}

class FiraAppShell extends ConsumerStatefulWidget {
  const FiraAppShell({super.key});

  @override
  ConsumerState<FiraAppShell> createState() => _FiraAppShellState();
}

class _FiraAppShellState extends ConsumerState<FiraAppShell> {
  int _index = FiraNavDestination.homeIndex;
  int _lastMobileBarIndex = FiraNavDestination.homeIndex;
  bool _compactRail = false;
  final Set<int> _mountedTabs = <int>{FiraNavDestination.homeIndex};
  final FiraScrollCollapseController _scrollCollapse =
      FiraScrollCollapseController();
  StreamSubscription<FiraDroppedPayload>? _dropSub;

  List<int> _activeMobileBarIndices({
    required bool onlineAnimeEnabled,
    required bool iptvEnabled,
    required bool podcastsEnabled,
    required bool discoverEnabled,
    required bool nsfwEnabled,
  }) => <int>[
    FiraNavDestination.homeIndex,
    FiraNavDestination.libraryIndex,
    if (onlineAnimeEnabled) FiraNavDestination.onlineAnimeIndex,
    if (iptvEnabled) FiraNavDestination.iptvIndex,
    if (podcastsEnabled) FiraNavDestination.podcastsIndex,
    if (discoverEnabled) FiraNavDestination.discoverIndex,
    if (nsfwEnabled) FiraNavDestination.nsfwIndex,
    FiraNavDestination.settingsIndex,
  ];

  @override
  void initState() {
    super.initState();
    AppDiagnosticLog.instance.installErrorHooks();
    unawaited(
      AppDiagnosticLog.instance.info('AppShell', 'FiraAppShell initialized'),
    );
    _dropSub = FileDropListener.instance.listen(_handleDroppedPayload);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(firaShellActiveProvider.notifier).setActive(true);
        final pendingLink = ref.read(pendingFiraDeepLinkProvider);
        if (pendingLink != null) {
          ref.read(pendingFiraDeepLinkProvider.notifier).clear();
          unawaited(
            dispatchRawFiraDeepLink(
              context,
              ref,
              pendingLink,
              onNavigateTab: _goTo,
            ),
          );
        }
        final bindingName = WidgetsBinding.instance.runtimeType.toString();
        if (!bindingName.contains('Test')) {
          ref.read(autoSyncControllerProvider.notifier).startPeriodicSync();
        }
      }
      unawaited(_checkStartupUpdate());
    });
  }

  Future<void> _checkStartupUpdate() async {
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    if (bindingName.contains('Test')) return;
    final res = await checkForFiraUpdate();
    if (!mounted || res is! AppUpdateAvailable) return;
    final skipped = await const UpdatePreferencesStore().isVersionSkipped(
      res.info.version,
    );
    if (!mounted || skipped) return;
    await showAppUpdateDialog(context, info: res.info, allowSkipVersion: true);
  }

  @override
  void dispose() {
    _scrollCollapse.dispose();
    unawaited(_dropSub?.cancel());
    super.dispose();
  }

  Future<void> _openDroppedPlaylistFile(String playlistPath) async {
    final l10n = AppLocalizations.of(context);
    final core = ref.read(firaCoreProvider);
    final activeProfileId =
        ref.read(activeFamilyProfileProvider).asData?.value.id;
    try {
      final raw = await core.getSetting(
        '__fira_query__:playlist:parse:$playlistPath',
      );
      if (!mounted) return;
      if (raw == null || raw.trim().isEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(l10n.playlistDropEmpty)),
        );
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List || decoded.isEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(l10n.playlistDropEmpty)),
        );
        return;
      }
      final targets = <FiraPlaybackTarget>[];
      final items = <FiraMediaItem>[];
      for (var i = 0; i < decoded.length; i++) {
        final entry = decoded[i];
        if (entry is! Map) continue;
        final uri = (entry['uri'] as String? ?? '').trim();
        if (uri.isEmpty) continue;
        final title = (entry['title'] as String? ?? '').trim();
        final durationMs = (entry['duration_ms'] as num?)?.toInt() ?? 0;
        final isRemote = entry['is_remote'] == true;
        final baseTarget = isRemote
            ? FiraPlaybackTarget(
                itemId: 0,
                itemUid: 'url:${uri.hashCode.abs().toRadixString(16)}',
                title: title.isEmpty ? uri : title,
                uri: uri,
                viaProxy: false,
                container: 'stream',
                sizeBytes: 0,
                resumePositionMs: 0,
                durationMs: durationMs,
                profileId: activeProfileId,
              )
            : FiraPlaybackTarget.directFile(uri).copyWith(
                profileId: activeProfileId,
              );
        final target = FiraPlaybackTarget(
          itemId: 0,
          itemUid: baseTarget.itemUid,
          title: title.isNotEmpty ? title : baseTarget.title,
          uri: baseTarget.uri,
          viaProxy: false,
          container: baseTarget.container,
          sizeBytes: 0,
          resumePositionMs: 0,
          durationMs: durationMs > 0 ? durationMs : baseTarget.durationMs,
          profileId: activeProfileId,
        );
        targets.add(target);
        items.add(
          FiraMediaItem(
            id: -(i + 1),
            uid: target.itemUid,
            kind: 'episode',
            episodeNo: i + 1,
            title: target.title,
            durationMs: target.durationMs,
            positionMs: 0,
            isWatched: false,
            isFavorite: false,
            childCount: 0,
          ),
        );
      }
      if (!mounted) return;
      if (targets.isEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(l10n.playlistDropEmpty)),
        );
        return;
      }
      final queue = FiraPlaybackQueue(items: items, currentIndex: 0);
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: targets.first,
            queue: queue,
            onResolveQueueEpisode: (idx) async =>
                (idx >= 0 && idx < targets.length) ? (targets[idx], null) : null,
          ),
        ),
      );
    } catch (e) {
      unawaited(
        AppDiagnosticLog.instance.error(
          'AppShell',
          'Dropped playlist failed: $playlistPath',
          e,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(l10n.playlistDropFailed('$e'))),
        );
      }
    }
  }

  Future<void> _openDroppedNetworkUrl(String rawUrl) async {
    FiraPlaybackTarget target;
    Map<String, String>? headers;
    try {
      final resolved = await resolvePastedUrlForPlayback(rawUrl: rawUrl);
      target = resolved.target;
      headers = resolved.httpHeaders;
    } catch (_) {
      final uri = Uri.tryParse(rawUrl.trim());
      final title = uri?.pathSegments.where((s) => s.isNotEmpty).lastOrNull ??
          rawUrl.trim();
      target = FiraPlaybackTarget(
        itemId: 0,
        itemUid: 'url:${rawUrl.hashCode.abs().toRadixString(16)}',
        title: title,
        uri: rawUrl.trim(),
        viaProxy: false,
        container: 'stream',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 0,
      );
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => VideoPlayerPage(target: target, httpHeaders: headers),
      ),
    );
  }

  Future<void> _handleDroppedPayload(FiraDroppedPayload payload) async {
    if (!mounted || payload.isEmpty) return;
    if (payload.playlistFiles.isNotEmpty) {
      await _openDroppedPlaylistFile(payload.playlistFiles.first);
      return;
    }
    if (payload.networkUrls.isNotEmpty) {
      await _openDroppedNetworkUrl(payload.networkUrls.first);
      return;
    }
    if (payload.videoFiles.isNotEmpty) {
      final firstFile = payload.videoFiles.first;
      if (payload.videoFiles.length == 1 &&
          detectLocalOpticalDisc(firstFile) != null) {
        await openLocalOpticalDisc(context, firstFile);
        return;
      }
      final activeProfileId =
          ref.read(activeFamilyProfileProvider).asData?.value.id;
      if (payload.videoFiles.length == 1) {
        final target = FiraPlaybackTarget.directFile(
          firstFile,
        ).copyWith(profileId: activeProfileId);
        await Navigator.of(context).push(
          FiraCinemaPageRoute<void>(
            builder: (_) => VideoPlayerPage(target: target),
          ),
        );
        return;
      }
      final targets = <FiraPlaybackTarget>[
        for (final path in payload.videoFiles)
          FiraPlaybackTarget.directFile(
            path,
          ).copyWith(profileId: activeProfileId),
      ];
      final items = <FiraMediaItem>[
        for (var i = 0; i < targets.length; i++)
          FiraMediaItem(
            id: -(i + 1),
            uid: targets[i].itemUid,
            kind: 'episode',
            episodeNo: i + 1,
            title: targets[i].title,
            durationMs: targets[i].durationMs,
            positionMs: 0,
            isWatched: false,
            isFavorite: false,
            childCount: 0,
          ),
      ];
      final queue = FiraPlaybackQueue(items: items, currentIndex: 0);
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: targets.first,
            queue: queue,
            onResolveQueueEpisode: (idx) async =>
                (idx >= 0 && idx < targets.length)
                ? (targets[idx], null)
                : null,
          ),
        ),
      );
      return;
    }
    if (payload.directories.isNotEmpty) {
      final dirPath = payload.directories.first;
      if (detectLocalOpticalDisc(dirPath) != null) {
        await openLocalOpticalDisc(context, dirPath);
        return;
      }
      final locale = Localizations.localeOf(context);
      final folderName =
          dirPath
              .split(RegExp(r'[/\\]'))
              .where((s) => s.isNotEmpty)
              .lastOrNull ??
          'Local Folder';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            deepLinkLocalized(
              locale,
              en: 'Add dropped folder to library?',
              zhHans: '添加拖拽文件夹到片库？',
              zhHant: '新增拖曳資料夾到片庫？',
              ja: 'ドロップしたフォルダをライブラリに追加しますか？',
            ),
          ),
          content: Text(dirPath),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(
                deepLinkLocalized(
                  locale,
                  en: 'Cancel',
                  zhHans: '取消',
                  zhHant: '取消',
                  ja: 'キャンセル',
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop(true),
              icon: const Icon(Icons.create_new_folder_rounded, size: 18),
              label: Text(
                deepLinkLocalized(
                  locale,
                  en: 'Add & Scan',
                  zhHans: '添加并扫描',
                  zhHant: '新增並掃描',
                  ja: '追加してスキャン',
                ),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final core = ref.read(firaCoreProvider);
      final progress = ref.read(firaTaskProgressProvider.notifier);
      try {
        final sourceId = await core.addSource(
          kind: 'local',
          name: folderName,
          address: dirPath,
        );
        if (sourceId != null && mounted) {
          progress.startScan(sourceId: sourceId, sourceName: folderName);
          final (added, updated) = await core.scanSource(sourceId);
          progress.finishScan(
            sourceId: sourceId,
            sourceName: folderName,
            added: added,
            updated: updated,
          );
          if (!mounted) return;
          ref.read(libraryRefreshTickProvider.notifier).bump();
          _goTo(1);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                deepLinkLocalized(
                  locale,
                  en: 'Imported "$folderName": $added added, $updated updated',
                  zhHans: '已导入「$folderName」：新增 $added，更新 $updated',
                  zhHant: '已匯入「$folderName」：新增 $added，更新 $updated',
                  ja: '「$folderName」を取り込みました：追加 $added、更新 $updated',
                ),
              ),
            ),
          );
          if (ref.read(autoEnrichAfterScanProvider)) {
            progress.startEnrich();
            unawaited(
              core.enrichLibrary().then((stats) {
                if (stats.processed > 0) {
                  progress.finishEnrich(
                    done: stats.processed,
                    total: stats.processed,
                    matched: stats.autoApplied,
                    pendingReview: stats.pendingReview,
                    failed: stats.noMatch,
                  );
                } else {
                  progress.clearEnrich();
                }
                if (mounted) {
                  ref.read(libraryRefreshTickProvider.notifier).bump();
                }
              }).catchError((Object e) {
                progress.finishEnrich(error: '$e');
              }),
            );
          }
        }
      } catch (e) {
        progress.finishScan(sourceName: folderName, error: '$e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                deepLinkLocalized(
                  locale,
                  en: 'Failed to import folder: $e',
                  zhHans: '导入文件夹失败：$e',
                  zhHant: '匯入資料夾失敗：$e',
                  ja: 'フォルダの取り込みに失敗しました：$e',
                ),
              ),
            ),
          );
        }
      }
    }
  }

  void _goTo(int idx) {
    final onlineAnimeEnabled = ref.read(officialOnlineAnimePluginProvider);
    final iptvEnabled = ref.read(officialIptvPluginProvider);
    final podcastsEnabled = ref.read(officialPodcastsPluginProvider);
    final discoverEnabled = ref.read(officialDiscoverPluginProvider);
    final isAppStore = ref.read(communityAppStoreChannelProvider);
    final isKids =
        ref.read(activeFamilyProfileProvider).asData?.value.isKids ?? false;
    final nsfwEnabled =
        !isAppStore &&
        !isKids &&
        ref.read(officialNsfwPluginConfigProvider).enabled;
    final isDisabledPluginTab =
        (idx == FiraNavDestination.onlineAnimeIndex && !onlineAnimeEnabled) ||
        (idx == FiraNavDestination.iptvIndex && !iptvEnabled) ||
        (idx == FiraNavDestination.podcastsIndex && !podcastsEnabled) ||
        (idx == FiraNavDestination.discoverIndex && !discoverEnabled) ||
        (idx == FiraNavDestination.nsfwIndex && !nsfwEnabled);
    final targetIdx = isDisabledPluginTab ? FiraNavDestination.homeIndex : idx;
    final mobileBarIndices = _activeMobileBarIndices(
      onlineAnimeEnabled: onlineAnimeEnabled,
      iptvEnabled: iptvEnabled,
      podcastsEnabled: podcastsEnabled,
      discoverEnabled: discoverEnabled,
      nsfwEnabled: nsfwEnabled,
    );
    _scrollCollapse.expand();
    setState(() {
      _index = targetIdx;
      _mountedTabs.add(targetIdx);
      if (mobileBarIndices.contains(targetIdx)) {
        _lastMobileBarIndex = targetIdx;
      }
    });
  }

  void _openRoute(Widget page) {
    Navigator.of(context).push(FiraCinemaPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
            showCommandPalette(context, onNavigateTab: _goTo),
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
            showCommandPalette(context, onNavigateTab: _goTo),
        const SingleActivator(LogicalKeyboardKey.keyU, control: true): () =>
            unawaited(showOpenUrlPlaybackDialog(context)),
        const SingleActivator(LogicalKeyboardKey.keyU, meta: true): () =>
            unawaited(showOpenUrlPlaybackDialog(context)),
      },
      child: ScrollConfiguration(
        behavior: const FiraDesktopScrollBehavior(),
        child: Focus(
          autofocus: false,
          child: ConnectPairingHost(
            startupDelay: const Duration(seconds: 3),
            child: Stack(
              children: [
                _buildShell(context),
                const FiraTaskProgressOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShell(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final widthClass = adaptive.widthClass;
    final onlineAnimeEnabled = ref.watch(officialOnlineAnimePluginProvider);
    final iptvEnabled = ref.watch(officialIptvPluginProvider);
    final podcastsEnabled = ref.watch(officialPodcastsPluginProvider);
    final discoverEnabled = ref.watch(officialDiscoverPluginProvider);
    final isAppStore = ref.watch(communityAppStoreChannelProvider);
    final nsfwConfig = ref.watch(officialNsfwPluginConfigProvider);
    final activeProfile =
        ref.watch(activeFamilyProfileProvider).value ??
        FiraUserProfile.defaultOwner;
    final nsfwEnabled =
        !isAppStore && !activeProfile.isKids && nsfwConfig.enabled;
    final podcastsLabel = pluginText(
      context,
      en: 'Podcasts',
      zhHans: '播客',
      zhHant: '播客',
      ja: 'ポッドキャスト',
    );
    final discoverLabel = pluginText(
      context,
      en: 'Discover',
      zhHans: '发现',
      zhHant: '探索',
      ja: '発見',
    );
    void openProfileSwitcher() {
      unawaited(
        showProfileSwitcherSheet(
          context,
          ref,
          onManageProfiles: () => _goTo(FiraNavDestination.settingsIndex),
        ),
      );
    }

    ref.listen<int?>(firaShellRequestedTabProvider, (_, requested) {
      if (requested != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ref.read(firaShellRequestedTabProvider.notifier).clear();
          _goTo(requested);
        });
      }
    });

    ref.listen<String?>(pendingFiraDeepLinkProvider, (_, pendingLink) {
      if (pendingLink != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ref.read(pendingFiraDeepLinkProvider.notifier).clear();
          unawaited(
            dispatchRawFiraDeepLink(
              context,
              ref,
              pendingLink,
              onNavigateTab: _goTo,
            ),
          );
        });
      }
    });

    ref.listen<bool>(officialOnlineAnimePluginProvider, (_, enabled) {
      if (!enabled && _index == FiraNavDestination.onlineAnimeIndex) {
        _goTo(FiraNavDestination.homeIndex);
      }
    });
    ref.listen<bool>(officialIptvPluginProvider, (_, enabled) {
      if (!enabled && _index == FiraNavDestination.iptvIndex) {
        _goTo(FiraNavDestination.homeIndex);
      }
    });
    ref.listen<bool>(officialPodcastsPluginProvider, (_, enabled) {
      if (!enabled && _index == FiraNavDestination.podcastsIndex) {
        _goTo(FiraNavDestination.homeIndex);
      }
    });
    ref.listen<bool>(officialDiscoverPluginProvider, (_, enabled) {
      if (!enabled && _index == FiraNavDestination.discoverIndex) {
        _goTo(FiraNavDestination.homeIndex);
      }
    });
    ref.listen<FiraNsfwPluginConfig>(officialNsfwPluginConfigProvider, (
      _,
      cfg,
    ) {
      final isKids =
          ref.read(activeFamilyProfileProvider).asData?.value.isKids ?? false;
      final canShowNsfw =
          !ref.read(communityAppStoreChannelProvider) && !isKids && cfg.enabled;
      if (!canShowNsfw && _index == FiraNavDestination.nsfwIndex) {
        _goTo(FiraNavDestination.homeIndex);
      }
    });
    ref.listen<AsyncValue<FiraUserProfile>>(activeFamilyProfileProvider, (
      _,
      next,
    ) {
      final isKids = next.asData?.value.isKids ?? false;
      if (isKids && _index == FiraNavDestination.nsfwIndex) {
        _goTo(FiraNavDestination.homeIndex);
      }
    });

    final isCurrentTabDisabled =
        (_index == FiraNavDestination.onlineAnimeIndex &&
            !onlineAnimeEnabled) ||
        (_index == FiraNavDestination.iptvIndex && !iptvEnabled) ||
        (_index == FiraNavDestination.podcastsIndex && !podcastsEnabled) ||
        (_index == FiraNavDestination.discoverIndex && !discoverEnabled) ||
        (_index == FiraNavDestination.nsfwIndex && !nsfwEnabled);
    if (isCurrentTabDisabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final animeOn = ref.read(officialOnlineAnimePluginProvider);
        final iptvOn = ref.read(officialIptvPluginProvider);
        final podcastsOn = ref.read(officialPodcastsPluginProvider);
        final discoverOn = ref.read(officialDiscoverPluginProvider);
        final isKids =
            ref.read(activeFamilyProfileProvider).asData?.value.isKids ?? false;
        final nsfwOn =
            !ref.read(communityAppStoreChannelProvider) &&
            !isKids &&
            ref.read(officialNsfwPluginConfigProvider).enabled;
        if ((_index == FiraNavDestination.onlineAnimeIndex && !animeOn) ||
            (_index == FiraNavDestination.iptvIndex && !iptvOn) ||
            (_index == FiraNavDestination.podcastsIndex && !podcastsOn) ||
            (_index == FiraNavDestination.discoverIndex && !discoverOn) ||
            (_index == FiraNavDestination.nsfwIndex && !nsfwOn)) {
          _goTo(FiraNavDestination.homeIndex);
        }
      });
    }
    final activeIndex = isCurrentTabDisabled
        ? FiraNavDestination.homeIndex
        : _index;

    final primaryDestinations = [
      FiraNavDestination(
        index: FiraNavDestination.homeIndex,
        icon: Icons.explore_outlined,
        selectedIcon: Icons.explore_rounded,
        label: l10n.navHome,
      ),
      FiraNavDestination(
        index: FiraNavDestination.libraryIndex,
        icon: Icons.video_library_outlined,
        selectedIcon: Icons.video_library_rounded,
        label: l10n.navLibrary,
      ),
      if (onlineAnimeEnabled)
        FiraNavDestination.onlineAnime(label: l10n.navAnime),
      if (iptvEnabled) FiraNavDestination.iptv(label: l10n.navIptv),
      if (podcastsEnabled) FiraNavDestination.podcasts(label: podcastsLabel),
      if (discoverEnabled) FiraNavDestination.discover(label: discoverLabel),
      if (nsfwEnabled) FiraNavDestination.nsfw(label: l10n.navNsfw),
      FiraNavDestination(
        index: FiraNavDestination.searchIndex,
        icon: Icons.search_rounded,
        selectedIcon: Icons.search_rounded,
        label: l10n.navSearch,
      ),
    ];

    final allTvDestinations = [
      ...primaryDestinations,
      FiraNavDestination(
        index: FiraNavDestination.sourcesIndex,
        icon: Icons.dns_outlined,
        selectedIcon: Icons.dns_rounded,
        label: l10n.navSources,
      ),
      FiraNavDestination(
        index: FiraNavDestination.settingsIndex,
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: l10n.navSettings,
      ),
    ];

    final isCompactMobile =
        !context.uiProfile.isTv && widthClass < WindowWidthClass.medium;

    final body = FiraDestinationStage(
      index: activeIndex,
      horizontal: isCompactMobile,
      child: IndexedStack(
        index: activeIndex,
        children: [
          RepaintBoundary(
            child: HomePage(
              onOpenSources: () => _goTo(FiraNavDestination.sourcesIndex),
              onOpenAnime: onlineAnimeEnabled
                  ? () => _goTo(FiraNavDestination.onlineAnimeIndex)
                  : null,
              onOpenIptv: iptvEnabled
                  ? () => _goTo(FiraNavDestination.iptvIndex)
                  : null,
              leadingTopAction: isCompactMobile
                  ? ActiveProfilePill(
                      profile: activeProfile,
                      compact: true,
                      overBackdrop: true,
                      onTap: openProfileSwitcher,
                    )
                  : null,
              onOpenCustomLibrary: (library) {
                ref
                    .read(activeCustomLibraryIdProvider.notifier)
                    .setActive(library.id);
                _goTo(FiraNavDestination.libraryIndex);
              },
            ),
          ),
          _mountedTabs.contains(FiraNavDestination.libraryIndex)
              ? RepaintBoundary(
                  child: LibraryPage(
                    onOpenSources: () => _goTo(FiraNavDestination.sourcesIndex),
                  ),
                )
              : const SizedBox.shrink(),
          (onlineAnimeEnabled &&
                  _mountedTabs.contains(FiraNavDestination.onlineAnimeIndex))
              ? const RepaintBoundary(child: OnlineAnimePage())
              : const SizedBox.shrink(),
          (iptvEnabled && _mountedTabs.contains(FiraNavDestination.iptvIndex))
              ? const RepaintBoundary(child: IptvPage())
              : const SizedBox.shrink(),
          _mountedTabs.contains(FiraNavDestination.searchIndex)
              ? const RepaintBoundary(child: SearchPage())
              : const SizedBox.shrink(),
          _mountedTabs.contains(FiraNavDestination.sourcesIndex)
              ? const RepaintBoundary(child: SourcesPage())
              : const SizedBox.shrink(),
          _mountedTabs.contains(FiraNavDestination.settingsIndex)
              ? RepaintBoundary(
                  child: SettingsPage(
                    mobileProfileAction: isCompactMobile
                        ? ActiveProfilePill(
                            profile: activeProfile,
                            compact: true,
                            onTap: openProfileSwitcher,
                          )
                        : null,
                  ),
                )
              : const SizedBox.shrink(),
          (nsfwEnabled && _mountedTabs.contains(FiraNavDestination.nsfwIndex))
              ? const RepaintBoundary(
                  child: NsfwVaultPage(embeddedInShell: true),
                )
              : const SizedBox.shrink(),
          (podcastsEnabled &&
                  _mountedTabs.contains(FiraNavDestination.podcastsIndex))
              ? const RepaintBoundary(child: PodcastsPage())
              : const SizedBox.shrink(),
          (discoverEnabled &&
                  _mountedTabs.contains(FiraNavDestination.discoverIndex))
              ? const RepaintBoundary(child: DiscoverPage())
              : const SizedBox.shrink(),
        ],
      ),
    );

    if (context.uiProfile.isTv) {
      final tvSelectedPos = allTvDestinations
          .indexWhere((d) => d.index == activeIndex)
          .clamp(0, allTvDestinations.length - 1);
      return Scaffold(
        body: TvNavRail(
          selectedIndex: tvSelectedPos,
          onDestinationSelected: (pos) => _goTo(allTvDestinations[pos].index),
          header: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const FiraBrandMark(size: 38),
              const SizedBox(height: 10),
              ActiveProfilePill(
                profile: activeProfile,
                compact: true,
                onTap: openProfileSwitcher,
              ),
            ],
          ),
          destinations: [
            for (final d in allTvDestinations)
              TvNavDestination(
                icon: d.icon,
                selectedIcon: d.selectedIcon,
                label: d.label,
              ),
          ],
          child: SafeArea(left: false, child: body),
        ),
      );
    }

    if (widthClass >= WindowWidthClass.expanded) {
      return Scaffold(
        body: Row(
          children: [
            FiraGlassSidebar(
              appTitle: l10n.appTitle,
              primaryDestinations: primaryDestinations,
              selectedIndex: activeIndex,
              compact: _compactRail,
              onToggleCompact: () =>
                  setState(() => _compactRail = !_compactRail),
              onSelectDestination: _goTo,
              onOpenUrl: () => unawaited(showOpenUrlPlaybackDialog(context)),
              onOpenDownloads: () => _openRoute(const DownloadsPage()),
              onOpenPlugins: () => _openRoute(const PluginsPage()),
              downloadsLabel: l10n.offlineTitle,
              pluginsLabel: l10n.pluginsTitle,
              sourcesLabel: l10n.navSources,
              settingsLabel: l10n.navSettings,
              profileWidget: ActiveProfilePill(
                profile: activeProfile,
                compact: _compactRail,
                onTap: openProfileSwitcher,
              ),
            ),
            Expanded(child: SafeArea(left: false, child: body)),
          ],
        ),
      );
    }

    if (widthClass == WindowWidthClass.medium) {
      return Scaffold(
        body: Row(
          children: [
            FiraMediumGlassRail(
              primaryDestinations: primaryDestinations,
              selectedIndex: activeIndex,
              onSelectDestination: _goTo,
              onOpenUrl: () => unawaited(showOpenUrlPlaybackDialog(context)),
              onOpenDownloads: () => _openRoute(const DownloadsPage()),
              onOpenPlugins: () => _openRoute(const PluginsPage()),
              downloadsLabel: l10n.offlineTitle,
              pluginsLabel: l10n.pluginsTitle,
              sourcesLabel: l10n.navSources,
              settingsLabel: l10n.navSettings,
              profileWidget: ActiveProfilePill(
                profile: activeProfile,
                compact: true,
                onTap: openProfileSwitcher,
              ),
            ),
            Expanded(child: SafeArea(left: false, child: body)),
          ],
        ),
      );
    }

    // Compact mobile (<600dp): edge-to-edge body + floating Liquid Glass capsule bar + detached Search orb
    final mobileBarIndices = _activeMobileBarIndices(
      onlineAnimeEnabled: onlineAnimeEnabled,
      iptvEnabled: iptvEnabled,
      podcastsEnabled: podcastsEnabled,
      discoverEnabled: discoverEnabled,
      nsfwEnabled: nsfwEnabled,
    );
    final mobileBarPos = mobileBarIndices.indexOf(activeIndex);
    final isMobileBarTab = mobileBarPos >= 0;
    final lastMobileBarPos = mobileBarIndices.indexOf(_lastMobileBarIndex);
    final mobileSelected = isMobileBarTab
        ? mobileBarPos
        : (lastMobileBarPos >= 0 ? lastMobileBarPos : 0);
    final mobileDestinations = [
      FiraFloatingNavDestination(
        icon: Icons.explore_outlined,
        selectedIcon: Icons.explore_rounded,
        label: l10n.navHome,
      ),
      FiraFloatingNavDestination(
        icon: Icons.video_library_outlined,
        selectedIcon: Icons.video_library_rounded,
        label: l10n.navLibrary,
      ),
      if (onlineAnimeEnabled)
        FiraFloatingNavDestination(
          icon: Icons.live_tv_outlined,
          selectedIcon: Icons.live_tv_rounded,
          label: l10n.navAnime,
          itemKey: const Key('nav_dest_online_anime'),
        ),
      if (iptvEnabled)
        FiraFloatingNavDestination(
          icon: Icons.tv_outlined,
          selectedIcon: Icons.tv_rounded,
          label: l10n.navIptv,
          itemKey: const Key('nav_dest_iptv'),
        ),
      if (podcastsEnabled)
        FiraFloatingNavDestination(
          icon: Icons.podcasts_outlined,
          selectedIcon: Icons.podcasts_rounded,
          label: podcastsLabel,
          itemKey: const Key('nav_dest_podcasts'),
        ),
      if (discoverEnabled)
        FiraFloatingNavDestination(
          icon: Icons.local_movies_outlined,
          selectedIcon: Icons.local_movies_rounded,
          label: discoverLabel,
          itemKey: const Key('nav_dest_discover'),
        ),
      if (nsfwEnabled)
        FiraFloatingNavDestination(
          icon: Icons.lock_outline_rounded,
          selectedIcon: Icons.lock_open_rounded,
          label: l10n.navNsfw,
          itemKey: const Key('nav_dest_nsfw'),
        ),
      FiraFloatingNavDestination(
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: l10n.navSettings,
      ),
    ];

    return Scaffold(
      extendBody: true,
      body: NotificationListener<ScrollNotification>(
        onNotification: _scrollCollapse.handleScrollNotification,
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              if (!isMobileBarTab)
                FiraMobileSubDestBar(
                  activeIndex: activeIndex,
                  title: activeIndex == FiraNavDestination.searchIndex
                      ? l10n.navSearch
                      : l10n.navSources,
                  sourcesLabel: l10n.navSources,
                  onBack: () => _goTo(
                    mobileBarIndices.contains(_lastMobileBarIndex)
                        ? _lastMobileBarIndex
                        : FiraNavDestination.homeIndex,
                  ),
                  onOpenSources: () => _goTo(FiraNavDestination.sourcesIndex),
                ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: _scrollCollapse,
        builder: (context, _) => FiraFloatingNavBar(
          destinations: mobileDestinations,
          selectedIndex: mobileSelected,
          isBarDestinationActive: isMobileBarTab,
          onDestinationSelected: (i) => _goTo(mobileBarIndices[i]),
          onOpenSearch: () => _goTo(FiraNavDestination.searchIndex),
          searchLabel: l10n.navSearch,
          isSearchActive: activeIndex == FiraNavDestination.searchIndex,
          collapsed: _scrollCollapse.isCollapsed,
        ),
      ),
    );
  }
}
