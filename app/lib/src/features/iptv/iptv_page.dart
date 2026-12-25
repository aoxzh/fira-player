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
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import '../anime/community_sources_consent.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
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
    _searchDebounce = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _query = value);
    });
  }

  DateTime get _now => widget.clock?.call() ?? DateTime.now().toUtc();

  Future<void> _launchChannel(
    IptvChannel channel,
    List<IptvChannel> filteredChannels,
  ) async {
    if (widget.onPlayChannel != null) {
      widget.onPlayChannel!(channel);
      return;
    }
    final target = buildIptvPlaybackTarget(channel);
    final idx = filteredChannels.indexWhere((c) => c.id == channel.id);
    final queue = filteredChannels.length > 1 && idx >= 0
        ? buildIptvChannelQueue(filteredChannels, idx)
        : null;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target,
          httpHeaders: channel.httpHeaders.isEmpty ? null : channel.httpHeaders,
          queue: queue,
          onResolveQueueEpisode: queue == null
              ? null
              : (nextIdx) async {
                  if (nextIdx < 0 || nextIdx >= filteredChannels.length) {
                    return null;
                  }
                  final nextCh = filteredChannels[nextIdx];
                  return (
                    buildIptvPlaybackTarget(nextCh),
                    nextCh.httpHeaders.isEmpty ? null : nextCh.httpHeaders,
                  );
                },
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

  List<IptvChannel> _filterChannels(IptvState state, DateTime now) {
    final q = _query.trim().toLowerCase();
    return state.allChannels.where((ch) {
      if (_favoritesOnly && !state.favoriteChannelIds.contains(ch.id)) {
        return false;
      }
      if (_selectedGroup != null && ch.group != _selectedGroup) {
        return false;
      }
      if (q.isEmpty) return true;
      if (ch.name.toLowerCase().contains(q) ||
          ch.group.toLowerCase().contains(q) ||
          ch.tvgChno.toLowerCase().contains(q)) {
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
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final state = ref.watch(iptvStateProvider);
    final community = ref.watch(communitySourcesProvider);
    final isAppStore = ref.watch(communityAppStoreChannelProvider);
    _maybeScheduleFirstRunConsent(community, state, isAppStore);
    final now = _now;
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    if (state.playlists.isEmpty) {
      return FiraEmptyState(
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
      );
    }

    final filtered = _filterChannels(state, now);
    final groups = state.groups;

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
                Wrap(
                  spacing: FiraSpacing.md,
                  runSpacing: FiraSpacing.sm,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: FiraSpacing.sm,
                          runSpacing: FiraSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              l10n.iptvTitle,
                              style: textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            TechBadge(
                              label: l10n.iptvChannelsCount(
                                state.allChannels.length,
                              ),
                              tone: TechBadgeTone.cyan,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.iptvSubtitle,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        if (!isAppStore)
                          OutlinedButton.icon(
                            onPressed: community.syncing
                                ? null
                                : () => showCommunitySourcesConsentDialog(
                                    context,
                                    ref,
                                    domain: CommunitySourceDomain.iptv,
                                  ),
                            icon: const Icon(Icons.public_rounded, size: 18),
                            label: Text(l10n.communitySourcesSyncNow),
                          ),
                        OutlinedButton.icon(
                          onPressed: state.isRefreshingEpg
                              ? null
                              : () async {
                                  final count = await ref
                                      .read(iptvStateProvider.notifier)
                                      .refreshEpg();
                                  if (!context.mounted) return;
                                  final err = ref
                                      .read(iptvStateProvider)
                                      .epgError;
                                  if (err.isNotEmpty) {
                                    ScaffoldMessenger.maybeOf(
                                      context,
                                    )?.showSnackBar(
                                      SnackBar(content: Text(err)),
                                    );
                                  } else if (count > 0) {
                                    ScaffoldMessenger.maybeOf(
                                      context,
                                    )?.showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          '${l10n.iptvRefreshEpg}: $count',
                                        ),
                                      ),
                                    );
                                  }
                                },
                          icon: const Icon(Icons.schedule_rounded, size: 18),
                          label: Text(l10n.iptvRefreshEpg),
                        ),
                        FilledButton.icon(
                          onPressed: _showImportDialog,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(l10n.iptvImportCta),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),

                // Playlists summary bar with delete action
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    for (final pl in state.playlists)
                      InputChip(
                        avatar: const Icon(Icons.playlist_play_rounded, size: 16),
                        label: Text('${pl.name} (${pl.channels.length})'),
                        deleteButtonTooltipMessage: l10n.iptvDeletePlaylist,
                        onDeleted: () => ref
                            .read(iptvStateProvider.notifier)
                            .deletePlaylist(pl.id),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),

                // Search bar + Favorites toggle
                Row(
                  children: [
                    Expanded(
                      child: TextField(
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
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    FilterChip(
                      avatar: Icon(
                        _favoritesOnly
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 18,
                        color: _favoritesOnly ? colors.flameGold : null,
                      ),
                      label: Text(l10n.iptvFavoritesOnly),
                      selected: _favoritesOnly,
                      onSelected: (v) => setState(() => _favoritesOnly = v),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),

                // Group filter pills
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: Text(l10n.iptvAllGroups),
                        selected: _selectedGroup == null,
                        onSelected: (_) => setState(() => _selectedGroup = null),
                      ),
                      for (final g in groups) ...[
                        const SizedBox(width: FiraSpacing.xs),
                        ChoiceChip(
                          label: Text(g),
                          selected: _selectedGroup == g,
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
            child: FiraEmptyState(
              pose: FiraMascotPose.thinking,
              title: l10n.animeNoSearchResults,
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.xs,
              gutter,
              FiraSpacing.xxxl,
            ),
            sliver: SliverGrid(
              delegate: SliverChildBuilderDelegate((context, idx) {
                final ch = filtered[idx];
                final isFav = state.favoriteChannelIds.contains(ch.id);
                final (nowProg, nextProg) = state.epg.nowAndNextForChannel(
                  ch,
                  now,
                );
                return _IptvChannelCard(
                  channel: ch,
                  isFavorite: isFav,
                  nowProgram: nowProg,
                  nextProgram: nextProg,
                  now: now,
                  onTap: () => unawaited(_launchChannel(ch, filtered)),
                  onToggleFavorite: () => ref
                      .read(iptvStateProvider.notifier)
                      .toggleFavorite(ch.id),
                );
              }, childCount: filtered.length),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 340,
                mainAxisSpacing: FiraSpacing.md,
                crossAxisSpacing: FiraSpacing.md,
                mainAxisExtent: 156,
              ),
            ),
          ),
      ],
    );
  }
}

class _IptvChannelCard extends StatefulWidget {
  const _IptvChannelCard({
    required this.channel,
    required this.isFavorite,
    required this.nowProgram,
    required this.nextProgram,
    required this.now,
    required this.onTap,
    required this.onToggleFavorite,
  });

  final IptvChannel channel;
  final bool isFavorite;
  final IptvEpgProgram? nowProgram;
  final IptvEpgProgram? nextProgram;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  State<_IptvChannelCard> createState() => _IptvChannelCardState();
}

class _IptvChannelCardState extends State<_IptvChannelCard> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final dur = disableAnimations ? Duration.zero : FiraDurations.fast;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final highlighted = (!isMobile && _hovered) || _focused;
    final scale = disableAnimations
        ? 1.0
        : (_pressed ? 0.98 : (highlighted ? 1.02 : 1.0));
    final channel = widget.channel;
    final nowProgram = widget.nowProgram;
    final nextProgram = widget.nextProgram;
    final progress = (nowProgram?.progressAt(widget.now) ?? 0.0).clamp(0.0, 1.0);

    final card = AnimatedScale(
      scale: scale,
      duration: dur,
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: dur,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: BorderRadius.circular(FiraRadius.md),
          border: Border.all(
            color: _focused
                ? colors.accent
                : highlighted
                ? colors.accent.withValues(alpha: 0.45)
                : colors.hairlineBorder,
            width: _focused ? 1.6 : (highlighted ? 1.1 : 0.75),
          ),
          boxShadow: highlighted
              ? [
                  BoxShadow(
                    color: colors.accent.withValues(
                      alpha: _focused ? 0.24 : 0.12,
                    ),
                    blurRadius: 14,
                  ),
                ]
              : const [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(FiraRadius.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onFocusChange: (hasFocus) {
              if (_focused != hasFocus) setState(() => _focused = hasFocus);
            },
            onHighlightChanged: _setPressed,
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(FiraSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colors.accentSoft,
                          borderRadius: BorderRadius.circular(FiraRadius.sm),
                          border: Border.all(color: colors.outline),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: channel.tvgLogo.isNotEmpty
                            ? Image.network(
                                channel.tvgLogo,
                                width: 40,
                                height: 40,
                                fit: BoxFit.contain,
                                cacheWidth: 80,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) =>
                                    _ChannelFallbackAvatar(
                                      channel: channel,
                                      colors: colors,
                                      textTheme: textTheme,
                                    ),
                              )
                            : _ChannelFallbackAvatar(
                                channel: channel,
                                colors: colors,
                                textTheme: textTheme,
                              ),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              channel.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              channel.group,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onToggleFavorite,
                        icon: Icon(
                          widget.isFavorite
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          color: widget.isFavorite
                              ? colors.flameGold
                              : colors.onSurfaceVariant,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  if (nowProgram != null) ...[
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.only(right: FiraSpacing.xs),
                          decoration: BoxDecoration(
                            color: colors.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            '${l10n.iptvNowPlaying}: ${nowProgram.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                      child: Container(
                        height: 4,
                        color: colors.surfaceVariant,
                        alignment: Alignment.centerLeft,
                        child: AnimatedFractionallySizedBox(
                          duration: dur,
                          curve: Curves.easeOutCubic,
                          widthFactor: progress,
                          child: ColoredBox(color: colors.accent),
                        ),
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      nextProgram != null
                          ? '${l10n.iptvNextUp}: ${nextProgram.title}'
                          : '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ] else
                    Text(
                      l10n.iptvNoEpg,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? card
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() {
                _hovered = false;
                _pressed = false;
              }),
              child: card,
            ),
    );
  }
}

class _ChannelFallbackAvatar extends StatelessWidget {
  const _ChannelFallbackAvatar({
    required this.channel,
    required this.colors,
    required this.textTheme,
  });

  final IptvChannel channel;
  final FiraColors colors;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) => channel.tvgChno.isNotEmpty
      ? Text(
          channel.tvgChno,
          style: textTheme.labelMedium?.copyWith(
            color: colors.accent,
            fontWeight: FontWeight.w800,
          ),
        )
      : Icon(Icons.live_tv_rounded, color: colors.accent, size: 20);
}
