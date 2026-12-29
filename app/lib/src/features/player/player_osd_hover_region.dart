// Desktop OSD hover guard, playback cursor auto-hide & live modal drawer stream host.
// Extracted from video_player_page.dart / player_unified_drawer.dart to respect <=1000-line guard.

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart'
    show MouseCursor, PointerExitEvent, PointerHoverEvent, SystemMouseCursors;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

/// Pure predicate determining whether the desktop mouse cursor should be hidden
/// over the player viewport during active playback.
bool shouldHidePlayerCursor({
  required bool osdVisible,
  required bool playing,
  required bool locked,
  required bool discMenuInteractive,
  required bool desktopPipActive,
  required bool pointerOverOsd,
}) =>
    !osdVisible &&
    playing &&
    !locked &&
    !discMenuInteractive &&
    !desktopPipActive &&
    !pointerOverOsd;

/// Wraps top or bottom OSD chrome so hovering a desktop pointer over controls
/// keeps the OSD open until the pointer leaves.
class PlayerOsdHoverGuard extends StatelessWidget {
  const PlayerOsdHoverGuard({
    super.key,
    required this.onHoverChanged,
    required this.child,
  });

  final ValueChanged<bool> onHoverChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      opaque: false,
      onEnter: (_) => onHoverChanged(true),
      onExit: (_) => onHoverChanged(false),
      child: child,
    );
  }
}

/// Root desktop viewport `MouseRegion` that hides the mouse cursor while video
/// plays with the OSD hidden, and restores it immediately on hover or pause.
class PlayerCursorAutoHideRegion extends StatelessWidget {
  const PlayerCursorAutoHideRegion({
    super.key,
    required this.osdVisibleListenable,
    required this.playingListenable,
    required this.desktopPipActiveListenable,
    required this.locked,
    required this.discMenuInteractive,
    required this.isPointerOverOsd,
    this.pointerOverOsdListenable,
    required this.onHover,
    required this.onExit,
    required this.child,
  });

  final ValueListenable<bool> osdVisibleListenable;
  final ValueListenable<bool> playingListenable;
  final ValueListenable<bool> desktopPipActiveListenable;
  final bool locked;
  final bool discMenuInteractive;
  final bool Function() isPointerOverOsd;
  final ValueListenable<bool>? pointerOverOsdListenable;
  final void Function(PointerHoverEvent event) onHover;
  final void Function(PointerExitEvent event) onExit;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        osdVisibleListenable,
        playingListenable,
        desktopPipActiveListenable,
        ?pointerOverOsdListenable,
      ]),
      builder: (_, innerChild) {
        final hideCursor = shouldHidePlayerCursor(
          osdVisible: osdVisibleListenable.value,
          playing: playingListenable.value,
          locked: locked,
          discMenuInteractive: discMenuInteractive,
          desktopPipActive: desktopPipActiveListenable.value,
          pointerOverOsd:
              pointerOverOsdListenable?.value ?? isPointerOverOsd(),
        );
        return MouseRegion(
          key: const Key('player_cursor_auto_hide_region'),
          cursor: hideCursor ? SystemMouseCursors.none : MouseCursor.defer,
          onHover: onHover,
          onExit: onExit,
          child: innerChild,
        );
      },
      child: child,
    );
  }
}

/// Subscribes an open modal player drawer to `player.stream.track` and
/// `player.stream.tracks` (plus optional native Media3 streams) so async
/// subtitle/audio updates refresh live.
class LivePlayerDrawerStreamHost extends StatefulWidget {
  const LivePlayerDrawerStreamHost({
    super.key,
    required this.player,
    this.extraTracksStream,
    this.extraActiveTrackStream,
    required this.builder,
  });

  final Player player;
  final Stream<Tracks>? extraTracksStream;
  final Stream<Track>? extraActiveTrackStream;
  final Widget Function(BuildContext context, VoidCallback refresh) builder;

  @override
  State<LivePlayerDrawerStreamHost> createState() =>
      _LivePlayerDrawerStreamHostState();
}

class _LivePlayerDrawerStreamHostState
    extends State<LivePlayerDrawerStreamHost> {
  StreamSubscription<Track>? _trackSub;
  StreamSubscription<Tracks>? _tracksSub;
  StreamSubscription<Tracks>? _extraTracksSub;
  StreamSubscription<Track>? _extraTrackSub;

  @override
  void initState() {
    super.initState();
    _attachStreams();
  }

  void _attachStreams() {
    _trackSub = widget.player.stream.track.listen((_) => _refresh());
    _tracksSub = widget.player.stream.tracks.listen((_) => _refresh());
    _extraTracksSub = widget.extraTracksStream?.listen((_) => _refresh());
    _extraTrackSub = widget.extraActiveTrackStream?.listen((_) => _refresh());
  }

  void _cancelStreams() {
    unawaited(_trackSub?.cancel());
    unawaited(_tracksSub?.cancel());
    unawaited(_extraTracksSub?.cancel());
    unawaited(_extraTrackSub?.cancel());
    _trackSub = null;
    _tracksSub = null;
    _extraTracksSub = null;
    _extraTrackSub = null;
  }

  @override
  void didUpdateWidget(covariant LivePlayerDrawerStreamHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player ||
        oldWidget.extraTracksStream != widget.extraTracksStream ||
        oldWidget.extraActiveTrackStream != widget.extraActiveTrackStream) {
      _cancelStreams();
      _attachStreams();
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _cancelStreams();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _refresh);
}
