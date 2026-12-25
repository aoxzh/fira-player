// Iwara-Compatible Creator Profile Page (`NsfwCreatorProfilePage`).
//
// Features:
// - Unified `SafeArea` + `FiraPageHeader(leading: BackButton)` (no raw `AppBar`)
// - Creator header card: avatar, display name, @username, bio, follower/video counts
// - Follow / Following toggle via `IwaraApiAdapter.toggleFollow` (graceful auth prompt)
// - Sort filter chips (`Latest`, `Popular`, `Views`, `Likes`) + paginated video grid
//   strictly respecting discreet `blurThumbnails`
// - Auto-pops immediately when `nsfwVaultUnlockedProvider` locks

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_official_plugins_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_detail_page.dart';
import 'nsfw_online_store.dart';
import 'nsfw_online_widgets.dart';
import 'nsfw_vault_widgets.dart';

class NsfwCreatorProfilePage extends ConsumerStatefulWidget {
  const NsfwCreatorProfilePage({
    super.key,
    required this.source,
    required this.username,
    this.userId,
    this.displayName,
    this.initialBlurThumbnails = true,
  });

  final NsfwSourceConfig source;
  final String username;
  final String? userId;
  final String? displayName;
  final bool initialBlurThumbnails;

  @override
  ConsumerState<NsfwCreatorProfilePage> createState() =>
      _NsfwCreatorProfilePageState();
}

class _NsfwCreatorProfilePageState
    extends ConsumerState<NsfwCreatorProfilePage> {
  static const List<NsfwIwaraSort> _creatorSorts = [
    NsfwIwaraSort.date,
    NsfwIwaraSort.popularity,
    NsfwIwaraSort.views,
    NsfwIwaraSort.likes,
  ];

  late bool _blurThumbnails;
  bool _loadingProfile = true;
  bool _loadingVideos = false;
  bool _togglingFollow = false;
  NsfwSourceFailure? _failure;
  NsfwCreatorProfile? _profile;
  NsfwIwaraSort _sort = NsfwIwaraSort.date;
  List<NsfwVideoSummary> _videos = const [];
  int _page = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _blurThumbnails = widget.initialBlurThumbnails;
    unawaited(_loadProfileAndVideos());
  }

  Future<void> _loadProfileAndVideos() async {
    setState(() {
      _loadingProfile = true;
      _failure = null;
    });
    final secret = ref.read(nsfwOnlineSecretsProvider)[widget.source.id];
    final adapter = ref.read(nsfwSourceEngineProvider).iwaraAdapter;
    try {
      final profile = await adapter.fetchCreatorProfile(
        widget.source,
        username: widget.username,
        secret: secret,
      );
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _loadingProfile = false;
      });
      await _loadVideos(reset: true);
    } on NsfwSourceFailure catch (f) {
      if (!mounted) return;
      setState(() {
        _failure = f;
        _loadingProfile = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _failure = NsfwHttpClient.classifyException(e);
        _loadingProfile = false;
      });
    }
  }

  Future<void> _loadVideos({required bool reset}) async {
    final uid = _profile?.userId ?? widget.userId;
    if (uid == null || uid.trim().isEmpty) return;
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      _loadingVideos = true;
      if (reset) _videos = const [];
    });
    try {
      final secret = ref.read(nsfwOnlineSecretsProvider)[widget.source.id];
      final res = await ref
          .read(nsfwSourceEngineProvider)
          .iwaraAdapter
          .fetchCreatorVideos(
            widget.source,
            userId: uid,
            page: nextPage,
            sort: _sort,
            secret: secret,
          );
      if (!mounted) return;
      setState(() {
        _videos = reset ? res.items : [..._videos, ...res.items];
        _page = res.page;
        _hasMore = res.hasMore;
        _loadingVideos = false;
      });
    } on NsfwSourceFailure catch (f) {
      if (!mounted) return;
      setState(() {
        _failure ??= f;
        _loadingVideos = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingVideos = false);
    }
  }

  Future<void> _toggleFollow() async {
    final profile = _profile;
    if (profile == null || _togglingFollow) return;
    final secret = ref.read(nsfwOnlineSecretsProvider)[widget.source.id];
    if (secret == null || (secret.token?.trim().isEmpty ?? true)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(NsfwL10n.of(context).signInRequiredAction)),
      );
      return;
    }
    setState(() => _togglingFollow = true);
    final nextFollowing = !profile.following;
    try {
      await ref
          .read(nsfwSourceEngineProvider)
          .iwaraAdapter
          .toggleFollow(
            widget.source,
            userId: profile.userId,
            following: nextFollowing,
            secret: secret,
          );
      if (!mounted) return;
      final delta = nextFollowing ? 1 : -1;
      setState(() {
        _profile = profile.copyWith(
          following: nextFollowing,
          followersCount: (profile.followersCount + delta).clamp(0, 1 << 30),
        );
        _togglingFollow = false;
      });
    } on NsfwSourceFailure catch (f) {
      if (!mounted) return;
      setState(() => _togglingFollow = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(f.message)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _togglingFollow = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  int _resolveGridColumns(FiraAdaptiveInfo adaptive) =>
      switch (adaptive.widthClass) {
        WindowWidthClass.compact => 2,
        WindowWidthClass.medium => 3,
        WindowWidthClass.expanded => 4,
        WindowWidthClass.large => 5,
        WindowWidthClass.extraLarge => 6,
      };

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(nsfwVaultUnlockedProvider, (prev, next) {
      if (prev == true && !next && mounted) {
        Navigator.of(context).maybePop();
      }
    });

    final l10n = AppLocalizations.of(context);
    final nl = NsfwL10n.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final profile = _profile;
    final headerTitle =
        profile?.displayName ?? widget.displayName ?? widget.username;

    return Scaffold(
      key: const Key('nsfw_creator_profile_page'),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FiraPageHeader(
              title: headerTitle,
              subtitle: '@${profile?.username ?? widget.username}',
              leading: IconButton(
                key: const Key('nsfw_creator_back_btn'),
                tooltip: l10n.nsfwVaultBackTooltip,
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.sm,
              ),
              actions: [
                IconButton(
                  key: const Key('nsfw_creator_blur_btn'),
                  tooltip: _blurThumbnails
                      ? l10n.nsfwVaultBlurTooltipOn
                      : l10n.nsfwVaultBlurTooltipOff,
                  onPressed: () =>
                      setState(() => _blurThumbnails = !_blurThumbnails),
                  icon: Icon(
                    _blurThumbnails
                        ? Icons.blur_on_rounded
                        : Icons.blur_off_rounded,
                  ),
                ),
                if (profile != null)
                  profile.following
                      ? OutlinedButton.icon(
                          key: const Key('nsfw_creator_follow_btn'),
                          onPressed: _togglingFollow
                              ? null
                              : () => unawaited(_toggleFollow()),
                          icon: const Icon(Icons.check_rounded, size: 17),
                          label: Text(nl.creatorFollowing),
                        )
                      : FilledButton.icon(
                          key: const Key('nsfw_creator_follow_btn'),
                          onPressed: _togglingFollow
                              ? null
                              : () => unawaited(_toggleFollow()),
                          icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                          label: Text(nl.creatorFollow),
                        ),
              ],
            ),
            Expanded(
              child: _loadingProfile
                  ? const Center(child: CircularProgressIndicator())
                  : _failure != null && profile == null
                  ? Padding(
                      padding: EdgeInsets.all(gutter),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: NsfwFailureBanner(
                          failure: _failure!,
                          sourceName: widget.source.name,
                          onRetry: _loadProfileAndVideos,
                        ),
                      ),
                    )
                  : CustomScrollView(
                      key: const Key('nsfw_creator_scroll'),
                      slivers: [
                        if (profile != null)
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              gutter,
                              FiraSpacing.xs,
                              gutter,
                              FiraSpacing.md,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: FiraSurfaceCard(
                                key: const Key('nsfw_creator_header_card'),
                                padding: const EdgeInsets.all(FiraSpacing.md),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    NsfwDiscreetPosterThumb(
                                      url: profile.avatarUrl,
                                      width: 64,
                                      height: 64,
                                      blurThumbnail: _blurThumbnails,
                                      blurLayerKey: const Key(
                                        'nsfw_creator_avatar_blur',
                                      ),
                                      fallbackLabel: profile.displayName,
                                    ),
                                    const SizedBox(width: FiraSpacing.md),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            profile.displayName,
                                            style: textTheme.titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                          const SizedBox(
                                            height: FiraSpacing.xs,
                                          ),
                                          Wrap(
                                            spacing: FiraSpacing.xs,
                                            runSpacing: FiraSpacing.xs,
                                            children: [
                                              FiraMetaTag(
                                                key: const Key(
                                                  'nsfw_creator_followers_tag',
                                                ),
                                                label: nl.creatorFollowersCount(
                                                  profile.followersCount,
                                                ),
                                              ),
                                              FiraMetaTag(
                                                key: const Key(
                                                  'nsfw_creator_videos_tag',
                                                ),
                                                label: nl.creatorVideosCount(
                                                  profile.videosCount > 0
                                                      ? profile.videosCount
                                                      : _videos.length,
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (profile.bio != null &&
                                              profile.bio!.isNotEmpty) ...[
                                            const SizedBox(
                                              height: FiraSpacing.sm,
                                            ),
                                            Text(
                                              profile.bio!,
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.bodySmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                    height: 1.4,
                                                  ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            gutter,
                            0,
                            gutter,
                            FiraSpacing.sm,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: SingleChildScrollView(
                              key: const Key('nsfw_creator_sort_bar'),
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (var i = 0; i < _creatorSorts.length; i++) ...[
                                    if (i > 0)
                                      const SizedBox(width: FiraSpacing.xs),
                                    ChoiceChip(
                                      key: Key(
                                        'nsfw_creator_sort_${_creatorSorts[i].wireValue}',
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      label: Text(
                                        nl.iwaraSortLabel(_creatorSorts[i]),
                                      ),
                                      selected: _sort == _creatorSorts[i],
                                      onSelected: (_) {
                                        if (_sort == _creatorSorts[i]) return;
                                        setState(() => _sort = _creatorSorts[i]);
                                        unawaited(_loadVideos(reset: true));
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (_loadingVideos && _videos.isEmpty)
                          const SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (_videos.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: FiraEmptyState(
                              pose: FiraMascotPose.sleeping,
                              title: headerTitle,
                              body: nl.creatorVideosEmpty,
                            ),
                          )
                        else ...[
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              gutter,
                              FiraSpacing.xs,
                              gutter,
                              _hasMore ? FiraSpacing.md : FiraSpacing.xxxl,
                            ),
                            sliver: SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: _resolveGridColumns(
                                      adaptive,
                                    ),
                                    childAspectRatio: 0.94,
                                    mainAxisSpacing: FiraSpacing.md,
                                    crossAxisSpacing: FiraSpacing.md,
                                  ),
                              delegate: SliverChildBuilderDelegate((
                                context,
                                idx,
                              ) {
                                final item = _videos[idx];
                                return NsfwOnlineVideoCard(
                                  key: Key('nsfw_creator_video_${item.itemId}'),
                                  item: item,
                                  blurThumbnails: _blurThumbnails,
                                  blurLayerKey: Key(
                                    'nsfw_creator_video_blur_${item.itemId}',
                                  ),
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => NsfwOnlineDetailPage(
                                        source: widget.source,
                                        summary: item,
                                        initialBlurThumbnails: _blurThumbnails,
                                      ),
                                    ),
                                  ),
                                );
                              }, childCount: _videos.length),
                            ),
                          ),
                          if (_hasMore)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(
                                  gutter,
                                  0,
                                  gutter,
                                  FiraSpacing.xxxl,
                                ),
                                child: Center(
                                  child: OutlinedButton.icon(
                                    key: const Key('nsfw_creator_load_more_btn'),
                                    onPressed: _loadingVideos
                                        ? null
                                        : () => unawaited(
                                            _loadVideos(reset: false),
                                          ),
                                    icon: _loadingVideos
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.expand_more_rounded,
                                            size: 18,
                                          ),
                                    label: Text(nl.loadMore),
                                  ),
                                ),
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
