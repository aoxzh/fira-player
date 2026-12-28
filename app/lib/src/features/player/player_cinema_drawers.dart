// In-player 2026 Cinema flagship controls:
// - Kazumi multi-route ("线路 1 / 线路 2") & episode switcher drawer
// - Jellyfin / fira-node stream quality & bitrate selector
// - Sleep timer (Off / 15m / 30m / 60m / End of Episode) with auto-pause
//
// All colors strictly sourced from `tokens.dart` (zero raw hex literals).

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'player_quality_controller.dart';

export 'player_quality_controller.dart';
export 'player_seekbar_track.dart';

/// Single episode entry for in-player Kazumi route/episode switching.
@immutable
class PlayerRouteEpisode {
  const PlayerRouteEpisode({required this.name, required this.url});

  final String name;
  final String url;
}

/// Playback route option (e.g. "线路 1", "线路 2") passed into `VideoPlayerPage`.
@immutable
class PlayerRouteOption {
  const PlayerRouteOption({required this.name, required this.episodes});

  final String name;
  final List<PlayerRouteEpisode> episodes;
}

/// Jellyfin / `fira-node` adaptive streaming quality & bitrate presets.
enum PlayerQualityPreset {
  original(maxBitrateKbps: null, maxHeight: null, shortLabel: 'Original'),
  p1080(maxBitrateKbps: 8000, maxHeight: 1080, shortLabel: '1080p · 8 Mbps'),
  p720(maxBitrateKbps: 4000, maxHeight: 720, shortLabel: '720p · 4 Mbps'),
  p480(maxBitrateKbps: 1500, maxHeight: 480, shortLabel: '480p · 1.5 Mbps');

  const PlayerQualityPreset({
    required this.maxBitrateKbps,
    required this.maxHeight,
    required this.shortLabel,
  });

  final int? maxBitrateKbps;
  final int? maxHeight;
  final String shortLabel;

  String localizedLabel(AppLocalizations l10n) =>
      this == original ? l10n.playerQualityOriginal : shortLabel;

  /// Rewrites a Jellyfin / `fira-node` HTTP(S) stream URL with bitrate/height
  /// parameters, or restores the clean original URI when [original] is chosen.
  String buildStreamUri(String originalUri) {
    final parsed = Uri.tryParse(originalUri);
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https')) {
      return originalUri;
    }
    final qp = Map<String, String>.from(parsed.queryParameters);
    if (this == original) {
      qp.remove('maxStreamingBitrate');
      qp.remove('maxHeight');
      qp.remove('videoBitRate');
    } else {
      final bps = (maxBitrateKbps! * 1000).toString();
      qp['maxStreamingBitrate'] = bps;
      qp['videoBitRate'] = bps;
      qp['maxHeight'] = maxHeight.toString();
    }
    return parsed.replace(queryParameters: qp.isEmpty ? null : qp).toString();
  }
}

/// Sleep timer options supported inside the fullscreen player.
enum PlayerSleepTimerPreset {
  off(duration: null),
  min15(duration: Duration(minutes: 15)),
  min30(duration: Duration(minutes: 30)),
  min60(duration: Duration(minutes: 60)),
  endOfEpisode(duration: null);

  const PlayerSleepTimerPreset({required this.duration});

  final Duration? duration;

  String localizedLabel(AppLocalizations l10n) => switch (this) {
    PlayerSleepTimerPreset.off => l10n.playerSleepOff,
    PlayerSleepTimerPreset.min15 => '15 min',
    PlayerSleepTimerPreset.min30 => '30 min',
    PlayerSleepTimerPreset.min60 => '60 min',
    PlayerSleepTimerPreset.endOfEpisode => l10n.playerSleepEndOfEpisode,
  };
}

/// Stateful countdown controller for the player Sleep Timer.
class PlayerSleepTimerController extends ChangeNotifier {
  PlayerSleepTimerController({this.onTriggerPause});

  final VoidCallback? onTriggerPause;
  Timer? _tickTimer;
  PlayerSleepTimerPreset _preset = PlayerSleepTimerPreset.off;
  Duration? _remaining;

  PlayerSleepTimerPreset get preset => _preset;
  Duration? get remaining => _remaining;
  bool get isActive => _preset != PlayerSleepTimerPreset.off;

  String get formattedRemaining {
    if (_preset == PlayerSleepTimerPreset.endOfEpisode) return 'EP';
    final rem = _remaining;
    if (rem == null) return '';
    final mins = rem.inMinutes;
    final secs = rem.inSeconds % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  /// Configures a sleep timer preset; pass [customDuration] for fast unit tests.
  void setPreset(PlayerSleepTimerPreset preset, {Duration? customDuration}) {
    _tickTimer?.cancel();
    _tickTimer = null;
    _preset = preset;
    if (preset == PlayerSleepTimerPreset.off ||
        preset == PlayerSleepTimerPreset.endOfEpisode) {
      _remaining = null;
      notifyListeners();
      return;
    }
    _remaining = customDuration ?? preset.duration!;
    notifyListeners();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    final rem = _remaining;
    if (rem == null) return;
    final next = rem - const Duration(seconds: 1);
    if (next <= Duration.zero) {
      _remaining = Duration.zero;
      _tickTimer?.cancel();
      _tickTimer = null;
      _preset = PlayerSleepTimerPreset.off;
      notifyListeners();
      onTriggerPause?.call();
      return;
    }
    _remaining = next;
    notifyListeners();
  }

  /// Invoked when the current episode finishes playback. Returns `true` if
  /// playback should pause and suppress auto-next.
  bool handleEpisodeCompleted() {
    if (_preset != PlayerSleepTimerPreset.endOfEpisode) return false;
    _preset = PlayerSleepTimerPreset.off;
    _remaining = null;
    notifyListeners();
    onTriggerPause?.call();
    return true;
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }
}

/// 统一影院抽屉顶栏（图标徽章 + 标题 + 可选计数/状态标签 + 关闭按钮），适配紧凑与桌面侧栏宽度。
class PlayerDrawerHeader extends StatelessWidget {
  const PlayerDrawerHeader({
    super.key,
    required this.icon,
    required this.title,
    this.accentColor,
    this.badgeLabel,
    this.onClose,
  });

  final IconData icon;
  final String title;
  final Color? accentColor;
  final String? badgeLabel;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tint = accentColor ?? colors.accent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.lg,
        FiraSpacing.md,
        FiraSpacing.sm,
        FiraSpacing.sm,
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(FiraRadius.control),
              border: Border.all(
                color: tint.withValues(alpha: 0.28),
                width: 0.75,
              ),
            ),
            child: Icon(icon, size: 17, color: tint),
          ),
          const SizedBox(width: FiraSpacing.sm + 2),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (badgeLabel != null && badgeLabel!.isNotEmpty) ...[
                  const SizedBox(width: FiraSpacing.xs + 2),
                  PlayerTrackBadgePill(
                    label: badgeLabel!,
                    tone: PlayerTrackBadgeTone.accent,
                  ),
                ],
              ],
            ),
          ),
          if (onClose != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: onClose,
              icon: Icon(
                Icons.close_rounded,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

/// 音轨/字幕/引擎状态徽标语义色调。
enum PlayerTrackBadgeTone { neutral, accent, cyan, gold }

/// 紧凑统一的轨道与引擎状态徽标（语言、编解码器、Dolby Atmos、HDR、Default、SDH 等）。
class PlayerTrackBadgePill extends StatelessWidget {
  const PlayerTrackBadgePill({
    super.key,
    required this.label,
    this.tone = PlayerTrackBadgeTone.neutral,
    this.icon,
  });

  final String label;
  final PlayerTrackBadgeTone tone;
  final IconData? icon;

  /// 根据轨道标签文本自动推断高亮语义（Atmos/HDR/Default/Forced/Codec）。
  static PlayerTrackBadgeTone inferToneForTag(String tag) {
    final lower = tag.trim().toLowerCase();
    if (lower.contains('atmos') ||
        lower.contains('dts:x') ||
        lower.contains('hdr') ||
        lower.contains('dolby vision') ||
        lower.contains('forced') ||
        lower.contains('强制')) {
      return PlayerTrackBadgeTone.gold;
    }
    if (lower.contains('truehd') ||
        lower.contains('dts-hd') ||
        lower.contains('flac') ||
        lower.contains('sdh') ||
        lower == 'ass' ||
        lower == 'pgs') {
      return PlayerTrackBadgeTone.cyan;
    }
    if (lower == 'default' || lower == '默认') {
      return PlayerTrackBadgeTone.accent;
    }
    return PlayerTrackBadgeTone.neutral;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final (Color fg, Color bg, Color border) = switch (tone) {
      PlayerTrackBadgeTone.accent => (
        colors.accent,
        colors.accent.withValues(alpha: 0.14),
        colors.accent.withValues(alpha: 0.34),
      ),
      PlayerTrackBadgeTone.cyan => (
        colors.cinemaCyan,
        colors.cinemaCyan.withValues(alpha: 0.14),
        colors.cinemaCyan.withValues(alpha: 0.34),
      ),
      PlayerTrackBadgeTone.gold => (
        colors.flameGold,
        colors.flameGold.withValues(alpha: 0.15),
        colors.flameGold.withValues(alpha: 0.36),
      ),
      PlayerTrackBadgeTone.neutral => (
        onSurface.withValues(alpha: 0.84),
        colors.surfaceVariant.withValues(alpha: 0.85),
        colors.hairlineBorder,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(color: border, width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: fg),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Fullscreen in-player Kazumi Route ("线路 1 / 线路 2") & Episode switcher sheet.
Future<void> showPlayerRoutesAndEpisodesSheet(
  BuildContext context, {
  required List<PlayerRouteOption> routes,
  required int activeRouteIndex,
  required int activeEpisodeIndex,
  required void Function(int routeIndex, int episodeIndex) onSelectEpisode,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: _PlayerRoutesSheetBody(
        routes: routes,
        initialRouteIndex: activeRouteIndex,
        activeRouteIndex: activeRouteIndex,
        activeEpisodeIndex: activeEpisodeIndex,
        onSelectEpisode: (r, e) {
          Navigator.of(ctx).pop();
          onSelectEpisode(r, e);
        },
      ),
    ),
  );
}

class _PlayerRoutesSheetBody extends StatefulWidget {
  const _PlayerRoutesSheetBody({
    required this.routes,
    required this.initialRouteIndex,
    required this.activeRouteIndex,
    required this.activeEpisodeIndex,
    required this.onSelectEpisode,
  });

  final List<PlayerRouteOption> routes;
  final int initialRouteIndex;
  final int activeRouteIndex;
  final int activeEpisodeIndex;
  final void Function(int routeIndex, int episodeIndex) onSelectEpisode;

  @override
  State<_PlayerRoutesSheetBody> createState() => _PlayerRoutesSheetBodyState();
}

class _PlayerRoutesSheetBodyState extends State<_PlayerRoutesSheetBody> {
  late int _selectedRoute;

  @override
  void initState() {
    super.initState();
    _selectedRoute = widget.routes.isEmpty
        ? 0
        : widget.initialRouteIndex.clamp(0, widget.routes.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final activeRoute =
        widget.routes.isEmpty ? null : widget.routes[_selectedRoute];

    return SafeArea(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PlayerDrawerHeader(
              icon: Icons.alt_route_rounded,
              title: l10n.playerRoutesTitle,
              accentColor: colors.accent,
              badgeLabel: activeRoute != null
                  ? '${activeRoute.episodes.length}'
                  : null,
              onClose: () => Navigator.of(context).pop(),
            ),
            const Divider(height: 1),
            if (widget.routes.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  FiraSpacing.sm,
                  FiraSpacing.lg,
                  0,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < widget.routes.length; i++) ...[
                        if (i > 0) const SizedBox(width: FiraSpacing.xs),
                        ChoiceChip(
                          label: Text(widget.routes[i].name),
                          selected: _selectedRoute == i,
                          onSelected: (_) => setState(() => _selectedRoute = i),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (activeRoute != null)
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(FiraSpacing.lg),
                  child: Wrap(
                    spacing: FiraSpacing.sm,
                    runSpacing: FiraSpacing.sm,
                    children: [
                      for (var i = 0; i < activeRoute.episodes.length; i++)
                        _EpisodeRouteChip(
                          label: activeRoute.episodes[i].name,
                          selected:
                              _selectedRoute == widget.activeRouteIndex &&
                              i == widget.activeEpisodeIndex,
                          onTap: () =>
                              widget.onSelectEpisode(_selectedRoute, i),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EpisodeRouteChip extends StatelessWidget {
  const _EpisodeRouteChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Material(
      color: selected ? colors.accent : colors.surfaceElevated,
      borderRadius: BorderRadius.circular(FiraRadius.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(FiraRadius.sm),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.md,
            vertical: FiraSpacing.sm,
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected
                  ? colors.onAccent
                  : Theme.of(context).colorScheme.onSurface,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }
}

/// Stream quality / bitrate selector modal (Original / 1080p / 720p / 480p).
/// For non-transcodable local or fixed-bitrate sources ([canTranscode] == false),
/// unavailable transcode tiers are hidden and only the original source is shown.
Future<void> showPlayerQualitySheet(
  BuildContext context, {
  required PlayerQualityPreset current,
  required ValueChanged<PlayerQualityPreset> onSelected,
  bool canTranscode = true,
  FiraPlaybackStreamInfo? streamInfo,
}) {
  final presets = availableQualityPresetsForSource(canTranscode: canTranscode);
  final effectiveCurrent = presets.contains(current)
      ? current
      : PlayerQualityPreset.original;
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final colors = ctx.firaColors;
      final zh = Localizations.localeOf(ctx).languageCode.startsWith('zh');
      final bitrateNote = streamInfo?.formatBitrateSummary(
        requestedPreset: effectiveCurrent,
        zh: zh,
      );
      final sourceSubtitleParts = <String>[
        if (streamInfo != null) streamInfo.deliveryModeLabel(zh: zh),
        if (!canTranscode)
          (zh ? '本地/固定码率源，不支持转码降码率' : 'Fixed-bitrate source · Direct play only'),
        ?bitrateNote,
      ];
      return Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerDrawerHeader(
                icon: Icons.high_quality_rounded,
                title: l10n.playerQualityTitle,
                accentColor: colors.cinemaCyan,
                badgeLabel: effectiveCurrent.localizedLabel(l10n),
                onClose: () => Navigator.of(ctx).pop(),
              ),
              const Divider(height: 1),
              if (streamInfo?.versionLabel != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    FiraSpacing.lg,
                    FiraSpacing.sm,
                    FiraSpacing.lg,
                    0,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          streamInfo!.versionLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      PlayerTrackBadgePill(
                        label: streamInfo.deliveryModeLabel(zh: zh),
                        tone: streamInfo.isTranscoding
                            ? PlayerTrackBadgeTone.gold
                            : PlayerTrackBadgeTone.cyan,
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm,
                  vertical: FiraSpacing.xs,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final preset in presets)
                      ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            FiraRadius.control,
                          ),
                        ),
                        selected: preset == effectiveCurrent,
                        selectedTileColor: colors.accent.withValues(alpha: 0.12),
                        title: Text(
                          preset.localizedLabel(l10n),
                          style: TextStyle(
                            fontWeight: preset == effectiveCurrent
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                        subtitle:
                            (preset == PlayerQualityPreset.original &&
                                sourceSubtitleParts.isNotEmpty)
                            ? Text(
                                sourceSubtitleParts.join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              )
                            : null,
                        trailing: preset == effectiveCurrent
                            ? Icon(Icons.check_rounded, color: colors.accent)
                            : null,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          if (preset != effectiveCurrent) {
                            onSelected(preset);
                          }
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Sleep timer modal (Off / 15m / 30m / 60m / End of Episode) with countdown.
Future<void> showPlayerSleepTimerSheet(
  BuildContext context, {
  required PlayerSleepTimerController controller,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final colors = ctx.firaColors;
      return Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: ListenableBuilder(
            listenable: controller,
            builder: (_, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlayerDrawerHeader(
                  icon: Icons.bedtime_outlined,
                  title: l10n.playerSleepTimerTitle,
                  accentColor: colors.flameGold,
                  badgeLabel: controller.isActive
                      ? controller.formattedRemaining
                      : null,
                  onClose: () => Navigator.of(ctx).pop(),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.sm,
                    vertical: FiraSpacing.xs,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final preset in PlayerSleepTimerPreset.values)
                        ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              FiraRadius.control,
                            ),
                          ),
                          selected: controller.preset == preset,
                          selectedTileColor: colors.flameGold.withValues(
                            alpha: 0.12,
                          ),
                          title: Text(
                            preset.localizedLabel(l10n),
                            style: TextStyle(
                              fontWeight: controller.preset == preset
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          trailing: controller.preset == preset
                              ? Icon(
                                  Icons.check_rounded,
                                  color: colors.flameGold,
                                )
                              : null,
                          onTap: () {
                            controller.setPreset(preset);
                            Navigator.of(ctx).pop();
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
