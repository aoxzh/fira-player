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
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.alt_route_rounded, color: colors.accent),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      l10n.playerRoutesTitle,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              if (widget.routes.length > 1) ...[
                const SizedBox(height: FiraSpacing.sm),
                SingleChildScrollView(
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
              ],
              const SizedBox(height: FiraSpacing.md),
              if (activeRoute != null)
                Flexible(
                  child: SingleChildScrollView(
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
Future<void> showPlayerQualitySheet(
  BuildContext context, {
  required PlayerQualityPreset current,
  required ValueChanged<PlayerQualityPreset> onSelected,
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.high_quality_rounded, color: colors.accent),
                title: Text(
                  l10n.playerQualityTitle,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              for (final preset in PlayerQualityPreset.values)
                ListTile(
                  title: Text(preset.localizedLabel(l10n)),
                  trailing: preset == current
                      ? Icon(Icons.check_rounded, color: colors.accent)
                      : null,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    onSelected(preset);
                  },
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
              ListTile(
                leading: Icon(Icons.bedtime_outlined, color: colors.flameGold),
                title: Text(
                  l10n.playerSleepTimerTitle,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                trailing: controller.isActive
                    ? Text(
                        controller.formattedRemaining,
                        style: TextStyle(
                          color: colors.flameGold,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : null,
              ),
              for (final preset in PlayerSleepTimerPreset.values)
                ListTile(
                  title: Text(preset.localizedLabel(l10n)),
                  trailing: controller.preset == preset
                      ? Icon(Icons.check_rounded, color: colors.accent)
                      : null,
                  onTap: () {
                    controller.setPreset(preset);
                    Navigator.of(ctx).pop();
                  },
                ),
            ],
          ),
        ),
      ),
      );
    },
  );
}
