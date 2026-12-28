// IPTV Live TV Hub Page: group filters, search, favorites, live Now/Next EPG
// progress bars, M3U/XMLTV import dialog, and 1-click VideoPlayerPage launch
// with per-channel User-Agent / Referer headers.
//
// Zero raw hex colors (tokens.dart exclusively) and zero bundled channels.

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../anime/community_sources_consent.dart';
import '../player/player_cinema_drawers.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import 'iptv_channel_card.dart';
import 'iptv_playlists_sheet.dart';
import 'iptv_service.dart';

/// Builds a [FiraPlaybackQueue] over the active filtered Live TV channel list
/// so users can zap Next/Prev channels directly inside [VideoPlayerPage].
FiraPlaybackQueue buildIptvChannelQueue(
  List<IptvChannel> channels,
  int currentIndex,
) => FiraPlaybackQueue(
  items: [
    for (var i = 0; i < channels.length; i++)
      FiraMediaItem(
        id: i + 1,
        uid: 'iptv:${channels[i].id}',
        kind: 'live',
        episodeNo: i + 1,
        title: channels[i].name,
        durationMs: 0,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
  ],
  currentIndex: currentIndex.clamp(0, (channels.length - 1).clamp(0, 1 << 30)),
);

FiraPlaybackTarget buildIptvPlaybackTarget(IptvChannel channel) =>
    FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'iptv:${channel.id}',
      title: channel.name,
      subtitle: channel.group,
      uri: channel.streamUrl,
      viaProxy: false,
      container: channel.streamUrl.toLowerCase().contains('.m3u8')
          ? 'hls'
          : 'ts',
      sizeBytes: 0,
      resumePositionMs: 0,
      durationMs: 0,
    );

/// Builds in-player [PlayerRouteOption] entries for a multi-line IPTV channel
/// so users can hot-switch lines directly inside [VideoPlayerPage] (GAP-09).
List<PlayerRouteOption> buildIptvLineRoutes(
  IptvGroupedChannel grouped, {
  required Locale locale,
  Map<String, String> playlistNamesById = const {},
}) => [
  for (var i = 0; i < grouped.lines.length; i++)
    PlayerRouteOption(
      name: formatIptvLineRouteLabel(
        locale,
        i,
        playlistNamesById[grouped.lines[i].playlistId],
      ),
      episodes: [
        PlayerRouteEpisode(
          name: grouped.lines[i].name,
          url: grouped.lines[i].streamUrl,
        ),
      ],
    ),
];

class IptvPage extends ConsumerStatefulWidget {
  const IptvPage({
    super.key,
    this.clock,
    this.onPlayChannel,
    this.autoPromptCommunitySources,
  });

  /// Injectable clock for deterministic EPG progress bar tests.
  final DateTime Function()? clock;

  /// Optional custom channel launch callback for tests.
  final ValueChanged<IptvChannel>? onPlayChannel;

  /// Optional test override controlling first-run community consent auto-prompt.
  final bool? autoPromptCommunitySources;

  @override
  ConsumerState<IptvPage> createState() => _IptvPageState();
}

class _IptvPageState extends ConsumerState<IptvPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  String _query = '';
  String? _selectedGroup;
  bool _favoritesOnly = false;
  bool _promptScheduled = false;

  void _maybeScheduleFirstRunConsent(
    CommunitySourcesState community,
    IptvState state,
    bool isAppStore,
  ) {
    if (_promptScheduled || isAppStore) return;
    final allowAuto =
        widget.autoPromptCommunitySources ??
        !ref.read(iptvStoreProvider).memoryOnly;
    if (!allowAuto) return;
    if (!community.hydrated ||
        community.hasPromptedFor(CommunitySourceDomain.iptv) ||
        state.playlists.isNotEmpty) {
      return;
    }
    _promptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        showCommunitySourcesConsentDialog(
          context,
          ref,
          domain: CommunitySourceDomain.iptv,
        ),
      );
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    if (value.isEmpty) {
      setState(() => _query = '');
      return;
    }
    // Immediately rebuild so the clear suffix button appears without debounce lag.
    setState(() {});
    _searchDebounce = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _query = value);
    });
  }

  DateTime get _now => widget.clock?.call() ?? DateTime.now().toUtc();

  Future<void> _launchChannelGroup(
    IptvGroupedChannel grouped,
    List<IptvGroupedChannel> filteredGroups,
    Map<String, String> playlistNamesById, {
    int initialLineIndex = 0,
  }) async {
    final safeLineIndex = initialLineIndex.clamp(0, grouped.lines.length - 1);
    final selectedChannel = grouped.lines[safeLineIndex];
    if (widget.onPlayChannel != null) {
      widget.onPlayChannel!(selectedChannel);
      return;
    }
    final locale = Localizations.localeOf(context);
    final target = buildIptvPlaybackTarget(selectedChannel);
    final flatChannels = [for (final g in filteredGroups) g.primary];
    final idx = filteredGroups.indexWhere(
      (g) => g.normalizedKey == grouped.normalizedKey,
    );
    final queue = flatChannels.length > 1 && idx >= 0
        ? buildIptvChannelQueue(flatChannels, idx)
        : null;
    final routes = grouped.hasMultipleLines
        ? buildIptvLineRoutes(
            grouped,
            locale: locale,
            playlistNamesById: playlistNamesById,
          )
        : const <PlayerRouteOption>[];
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target,
          httpHeaders: selectedChannel.httpHeaders.isEmpty
              ? null
              : selectedChannel.httpHeaders,
          queue: queue,
          onResolveQueueEpisode: queue == null
              ? null
              : (nextIdx) async {
                  if (nextIdx < 0 || nextIdx >= flatChannels.length) {
                    return null;
                  }
                  final nextCh = flatChannels[nextIdx];
                  return (
                    buildIptvPlaybackTarget(nextCh),
                    nextCh.httpHeaders.isEmpty ? null : nextCh.httpHeaders,
                  );
                },
          routes: routes,
          initialRouteIndex: safeLineIndex,
          onResolveRouteEpisode: routes.isEmpty
              ? null
              : (routeIdx, _) async {
                  if (routeIdx < 0 || routeIdx >= grouped.lines.length) {
                    return null;
                  }
                  final line = grouped.lines[routeIdx];
                  return (
                    buildIptvPlaybackTarget(line),
                    line.httpHeaders.isEmpty ? null : line.httpHeaders,
                  );
                },
        ),
      ),
    );
  }

  Future<void> _refreshEpgWithFeedback() async {
    final l10n = AppLocalizations.of(context);
    final count = await ref.read(iptvStateProvider.notifier).refreshEpg();
    if (!mounted) return;
    final err = ref.read(iptvStateProvider).epgError;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          err.isNotEmpty
              ? err
              : (count > 0 ? '${l10n.iptvRefreshEpg}: $count' : l10n.iptvNoEpg),
        ),
      ),
    );
  }

  Future<void> _showImportDialog() async {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final nameCtrl = TextEditingController(text: 'Live TV');
    final inputCtrl = TextEditingController();
    final epgCtrl = TextEditingController();
    var mode = 0; // 0 = Paste M3U, 1 = URL
    String? errorText;
    var submitting = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(l10n.iptvImportCta),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.iptvImportDisclaimer,
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.md),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    children: [
                      ChoiceChip(
                        label: Text(l10n.iptvImportPaste),
                        selected: mode == 0,
                        onSelected: (_) => setDialogState(() => mode = 0),
                      ),
                      ChoiceChip(
                        label: Text(l10n.iptvImportUrl),
                        selected: mode == 1,
                        onSelected: (_) => setDialogState(() => mode = 1),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.folder_open_rounded, size: 16),
                        label: Text(l10n.iptvImportFile),
                        onPressed: () async {
                          final picked = await FilePicker.pickFiles(
                            type: FileType.custom,
                            allowedExtensions: const ['m3u', 'm3u8', 'txt'],
                          );
                          final path = picked.isEmpty ? null : picked.first.path;
                          if (path == null) return;
                          final text = await File(path).readAsString();
                          inputCtrl.text = text;
                          final fname = path
                              .split(RegExp(r'[/\\]'))
                              .last
                              .replaceAll(RegExp(r'\.(m3u8?|txt)$'), '');
                          if (fname.isNotEmpty) nameCtrl.text = fname;
                          setDialogState(() {
                            mode = 0;
                            errorText = null;
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.md),
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: l10n.iptvPlaylistNameLabel,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  TextField(
                    controller: inputCtrl,
                    minLines: mode == 0 ? 4 : 1,
                    maxLines: mode == 0 ? 8 : 2,
                    decoration: InputDecoration(
                      labelText: mode == 0
                          ? '#EXTM3U / #EXTINF...'
                          : 'https://example.invalid/playlist.m3u8',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  TextField(
                    controller: epgCtrl,
                    decoration: InputDecoration(
                      labelText: l10n.iptvEpgUrlLabel,
                      hintText: 'https://example.invalid/epg.xml',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      errorText!,
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: colors.danger,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: Text(l10n.serverCancel),
            ),
            FilledButton.icon(
              onPressed: submitting
                  ? null
                  : () async {
                      final raw = inputCtrl.text.trim();
                      if (raw.isEmpty) return;
                      setDialogState(() {
                        submitting = true;
                        errorText = null;
                      });
                      try {
                        final ctrl = ref.read(iptvStateProvider.notifier);
                        if (mode == 1) {
                          await ctrl.importM3uUrl(
                            name: nameCtrl.text,
                            url: raw,
                            epgUrl: epgCtrl.text.trim(),
                          );
                        } else {
                          await ctrl.importM3uText(
                            name: nameCtrl.text,
                            content: raw,
                            epgUrl: epgCtrl.text.trim(),
                          );
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      } catch (e) {
                        setDialogState(() {
                          submitting = false;
                          errorText = '$e';
                        });
                      }
                    },
              icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
              label: Text(l10n.iptvImportCta),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    inputCtrl.dispose();
    epgCtrl.dispose();
  }

  bool _isGroupFavorited(IptvGroupedChannel grouped, Set<String> favIds) =>
      grouped.lines.any((line) => favIds.contains(line.id));

  List<IptvGroupedChannel> _filterGroupedChannels(
    List<IptvGroupedChannel> allGrouped,
    IptvState state,
    DateTime now,
    String? effectiveGroup,
  ) {
    final q = _query.trim().toLowerCase();
    return allGrouped.where((grouped) {
      final ch = grouped.primary;
      if (_favoritesOnly &&
          !_isGroupFavorited(grouped, state.favoriteChannelIds)) {
        return false;
      }
      if (effectiveGroup != null &&
          !grouped.lines.any((l) => l.group == effectiveGroup)) {
        return false;
      }
      if (q.isEmpty) return true;
      if (grouped.lines.any(
        (l) =>
            l.name.toLowerCase().contains(q) ||
            l.group.toLowerCase().contains(q) ||
            l.tvgChno.toLowerCase().contains(q),
      )) {
        return true;
      }
      final (nowProg, nextProg) = state.epg.nowAndNextForChannel(ch, now);
      return (nowProg?.title.toLowerCase().contains(q) ?? false) ||
          (nextProg?.title.toLowerCase().contains(q) ?? false);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final state = ref.watch(iptvStateProvider);
    final community = ref.watch(communitySourcesProvider);
    final isAppStore = ref.watch(communityAppStoreChannelProvider);
    _maybeScheduleFirstRunConsent(community, state, isAppStore);
    final now = _now;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final bottomClearance = adaptive.shellBottomClearanceFor(context);

    if (state.playlists.isEmpty) {
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.xl,
              gutter,
              FiraSpacing.md,
            ),
            sliver: SliverToBoxAdapter(
              child: FiraPageHeader(
                title: l10n.iptvTitle,
                subtitle: l10n.iptvSubtitle,
              ),
            ),
          ),
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, bottomClearance),
              child: FiraEmptyState(
                pose: FiraMascotPose.happy,
                title: l10n.iptvEmptyTitle,
                body: l10n.iptvEmptyBody,
                primaryAction: FilledButton.icon(
                  onPressed: _showImportDialog,
                  icon: const Icon(Icons.live_tv_rounded),
                  label: Text(l10n.iptvImportCta),
                ),
                secondaryAction: !isAppStore
                    ? OutlinedButton.icon(
                        onPressed: community.syncing
                            ? null
                            : () => showCommunitySourcesConsentDialog(
                                context,
                                ref,
                                domain: CommunitySourceDomain.iptv,
                              ),
                        icon: const Icon(Icons.public_rounded),
                        label: Text(l10n.communitySourcesSyncNow),
                      )
                    : null,
              ),
            ),
          ),
        ],
      );
    }

    final playlistNamesById = {
      for (final p in state.playlists) p.id: p.name,
    };
    final groupedAll = groupIptvChannelsByLine(state.allChannels);
    final favGroupCount = groupedAll
        .where((g) => _isGroupFavorited(g, state.favoriteChannelIds))
        .length;
    final groups = state.groups;
    final effectiveGroup =
        (_selectedGroup != null && groups.contains(_selectedGroup))
        ? _selectedGroup
        : null;
    final filtered = _filterGroupedChannels(
      groupedAll,
      state,
      now,
      effectiveGroup,
    );

    final managePlaylistsLabel = iptvLocalizedText(
      locale,
      en: 'Manage Playlists',
      zhHans: '管理订阅',
      zhHant: '管理訂閱',
      ja: 'プレイリスト',
    );
    final overflowTooltip = iptvLocalizedText(
      locale,
      en: 'More options',
      zhHans: '更多操作',
      zhHant: '更多操作',
      ja: 'その他',
    );

    void openPlaylistsSheet() {
      unawaited(
        showIptvPlaylistsSheet(
          context: context,
          onImportPlaylist: () => unawaited(_showImportDialog()),
          onRefreshEpg: _refreshEpgWithFeedback,
        ),
      );
    }

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.md,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Row 1: Unified FiraPageHeader (1 Primary + 1 Secondary + ••• Overflow)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final compactHeader = constraints.maxWidth < 600;
                    final headerSubtitle =
                        '${l10n.iptvChannelsCount(groupedAll.length)} · ${l10n.iptvSubtitle}';
                    final manageBtn = compactHeader
                        ? IconButton(
                            key: const Key('iptv_manage_playlists_btn'),
                            tooltip:
                                '$managePlaylistsLabel (${state.playlists.length})',
                            onPressed: openPlaylistsSheet,
                            style: IconButton.styleFrom(
                              side: BorderSide(color: colors.hairlineBorder),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.control,
                                ),
                              ),
                              minimumSize: const Size(
                                FiraSizes.touchTargetMin,
                                FiraSizes.touchTargetMin,
                              ),
                              padding: EdgeInsets.zero,
                            ),
                            icon: const Icon(
                              Icons.playlist_play_rounded,
                              size: 19,
                            ),
                          )
                        : OutlinedButton.icon(
                            key: const Key('iptv_manage_playlists_btn'),
                            onPressed: openPlaylistsSheet,
                            icon: const Icon(
                              Icons.playlist_play_rounded,
                              size: 17,
                            ),
                            label: Text(
                              '$managePlaylistsLabel (${state.playlists.length})',
                            ),
                          );
                    final importBtn = compactHeader
                        ? IconButton.filled(
                            key: const Key('iptv_import_btn'),
                            tooltip: l10n.iptvImportCta,
                            onPressed: _showImportDialog,
                            style: IconButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.control,
                                ),
                              ),
                              minimumSize: const Size(
                                FiraSizes.touchTargetMin,
                                FiraSizes.touchTargetMin,
                              ),
                              padding: EdgeInsets.zero,
                            ),
                            icon: const Icon(Icons.add_rounded, size: 19),
                          )
                        : FilledButton.icon(
                            key: const Key('iptv_import_btn'),
                            onPressed: _showImportDialog,
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: Text(l10n.iptvImportCta),
                          );
                    final overflowBtn = PopupMenuButton<String>(
                      key: const Key('iptv_header_overflow_btn'),
                      tooltip: overflowTooltip,
                      icon: const Icon(Icons.more_horiz_rounded),
                      onSelected: (action) {
                        switch (action) {
                          case 'refresh_epg':
                            unawaited(_refreshEpgWithFeedback());
                          case 'manage_playlists':
                            openPlaylistsSheet();
                          case 'sync_community':
                            unawaited(
                              showCommunitySourcesConsentDialog(
                                context,
                                ref,
                                domain: CommunitySourceDomain.iptv,
                              ),
                            );
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem<String>(
                          key: const Key('iptv_overflow_refresh_epg'),
                          value: 'refresh_epg',
                          enabled: !state.isRefreshingEpg,
                          child: Row(
                            children: [
                              const Icon(Icons.schedule_rounded, size: 18),
                              const SizedBox(width: FiraSpacing.sm),
                              Flexible(
                                child: Text(
                                  l10n.iptvRefreshEpg,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        PopupMenuItem<String>(
                          value: 'manage_playlists',
                          child: Row(
                            children: [
                              const Icon(Icons.playlist_play_rounded, size: 18),
                              const SizedBox(width: FiraSpacing.sm),
                              Flexible(
                                child: Text(
                                  '$managePlaylistsLabel (${state.playlists.length})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!isAppStore)
                          PopupMenuItem<String>(
                            value: 'sync_community',
                            enabled: !community.syncing,
                            child: Row(
                              children: [
                                const Icon(Icons.public_rounded, size: 18),
                                const SizedBox(width: FiraSpacing.sm),
                                Flexible(
                                  child: Text(
                                    l10n.communitySourcesSyncNow,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );

                    return FiraPageHeader(
                      title: l10n.iptvTitle,
                      subtitle: headerSubtitle,
                      actions: [manageBtn, importBtn, overflowBtn],
                    );
                  },
                ),
                const SizedBox(height: FiraSpacing.md),

                // Row 2: Clean search bar with immediate clear button
                TextField(
                  controller: _searchCtrl,
                  onChanged: _onSearchChanged,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: l10n.iptvSearchHint,
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: _searchCtrl.text.isEmpty && _query.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              _searchDebounce?.cancel();
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close_rounded, size: 18),
                          ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm + 2),

                // Row 3: Single horizontal group strip (All | Favorites (N) | Groups...)
                SingleChildScrollView(
                  key: const Key('iptv_group_filter_bar'),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        key: const Key('iptv_group_chip_all'),
                        visualDensity: VisualDensity.compact,
                        label: Text(l10n.iptvAllGroups),
                        selected: effectiveGroup == null && !_favoritesOnly,
                        onSelected: (_) => setState(() {
                          _selectedGroup = null;
                          _favoritesOnly = false;
                        }),
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      FilterChip(
                        key: const Key('iptv_group_chip_favorites'),
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          _favoritesOnly
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 16,
                          color: _favoritesOnly
                              ? colors.accent
                              : colors.onSurfaceVariant,
                        ),
                        label: Text(
                          favGroupCount > 0
                              ? '${l10n.iptvFavoritesOnly} ($favGroupCount)'
                              : l10n.iptvFavoritesOnly,
                        ),
                        selected: _favoritesOnly,
                        onSelected: (v) => setState(() => _favoritesOnly = v),
                      ),
                      for (final g in groups) ...[
                        const SizedBox(width: FiraSpacing.xs),
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(g),
                          selected: effectiveGroup == g,
                          onSelected: (_) => setState(() => _selectedGroup = g),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (filtered.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomClearance),
              child: FiraEmptyState(
                pose: FiraMascotPose.thinking,
                title: l10n.animeNoSearchResults,
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.xs,
              gutter,
              bottomClearance,
            ),
            sliver: SliverGrid(
              delegate: SliverChildBuilderDelegate((context, idx) {
                final grouped = filtered[idx];
                final ch = grouped.primary;
                final isFav = _isGroupFavorited(
                  grouped,
                  state.favoriteChannelIds,
                );
                final (nowProg, nextProg) = state.epg.nowAndNextForChannel(
                  ch,
                  now,
                );
                return IptvChannelCard(
                  channel: ch,
                  isFavorite: isFav,
                  nowProgram: nowProg,
                  nextProgram: nextProg,
                  now: now,
                  lineCount: grouped.lineCount,
                  onPickLine: grouped.hasMultipleLines
                      ? () => unawaited(
                          showIptvChannelLinesSheet(
                            context: context,
                            grouped: grouped,
                            playlistNamesById: playlistNamesById,
                            onSelectLineIndex: (lineIdx) => unawaited(
                              _launchChannelGroup(
                                grouped,
                                filtered,
                                playlistNamesById,
                                initialLineIndex: lineIdx,
                              ),
                            ),
                          ),
                        )
                      : null,
                  onTap: () => unawaited(
                    _launchChannelGroup(grouped, filtered, playlistNamesById),
                  ),
                  onToggleFavorite: () => ref
                      .read(iptvStateProvider.notifier)
                      .toggleFavoriteGroup(grouped),
                );
              }, childCount: filtered.length),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: adaptive.isCompact ? 420 : 340,
                mainAxisSpacing: FiraSpacing.md,
                crossAxisSpacing: FiraSpacing.md,
                mainAxisExtent: 152,
              ),
            ),
          ),
      ],
    );
  }
}
