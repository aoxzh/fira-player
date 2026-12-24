// Interactive DVD & Blu-ray Disc Menu input bridge (HC-Player / mpv 0.42+ parity).
//
// Translates mouse hover, clicks/taps, and keyboard navigation into libmpv
// `discnav` commands (`mouse-move`, `mouse-click`, `up`, `down`, `left`, `right`,
// `select`, `prev`, `menu`, `popup`) with exact letterbox/crop coordinate mapping,
// and configures `bluray-device` / `dvd-device` before opening `bd://menu` / `dvd://menu`.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import 'bluray_menu_overlay.dart';

/// Supported optical disc formats for native mpv interactive menus.
enum OpticalDiscKind {
  bluray,
  dvd,
}

/// Configuration for launching a local optical disc folder (`BDMV` / `VIDEO_TS`)
/// or `.iso` image via libmpv's `bluray-device` / `dvd-device` + `bd://` / `dvd://`.
@immutable
class OpticalDiscLaunchConfig {
  const OpticalDiscLaunchConfig({
    required this.discPath,
    required this.kind,
    this.interactiveMenu = true,
    this.titleIndex,
    this.fallbackPlayableUri,
    this.fallbackViaProxy = false,
  });

  final String discPath;
  final OpticalDiscKind kind;
  final bool interactiveMenu;
  final int? titleIndex;
  final String? fallbackPlayableUri;
  final bool fallbackViaProxy;

  String get mpvDeviceProperty =>
      kind == OpticalDiscKind.bluray ? 'bluray-device' : 'dvd-device';

  String get mpvUri {
    final scheme = kind == OpticalDiscKind.bluray ? 'bd://' : 'dvd://';
    if (interactiveMenu) return '${scheme}menu';
    if (titleIndex != null && titleIndex! >= 0) return '$scheme$titleIndex';
    return scheme;
  }

  OpticalDiscLaunchConfig copyWith({
    String? discPath,
    OpticalDiscKind? kind,
    bool? interactiveMenu,
    int? titleIndex,
    String? fallbackPlayableUri,
    bool? fallbackViaProxy,
  }) {
    return OpticalDiscLaunchConfig(
      discPath: discPath ?? this.discPath,
      kind: kind ?? this.kind,
      interactiveMenu: interactiveMenu ?? this.interactiveMenu,
      titleIndex: titleIndex ?? this.titleIndex,
      fallbackPlayableUri: fallbackPlayableUri ?? this.fallbackPlayableUri,
      fallbackViaProxy: fallbackViaProxy ?? this.fallbackViaProxy,
    );
  }
}

/// Maps a Flutter local viewport coordinate onto normalized `[0.0, 1.0]` source
/// video coordinates, accurately accounting for [BoxFit] letterboxing and cover crop.
///
/// Returns `null` when [localPosition] falls outside the active video area
/// (for example in top/bottom or left/right black bars under [BoxFit.contain]).
Offset? mapViewportPointToVideoNormalized({
  required Offset localPosition,
  required Size viewportSize,
  required int? videoWidth,
  required int? videoHeight,
  required BoxFit fit,
}) {
  if (viewportSize.width <= 0 || viewportSize.height <= 0) return null;

  final srcW = (videoWidth != null && videoWidth > 0)
      ? videoWidth.toDouble()
      : viewportSize.width;
  final srcH = (videoHeight != null && videoHeight > 0)
      ? videoHeight.toDouble()
      : viewportSize.height;
  final sourceSize = Size(srcW, srcH);

  final fitted = applyBoxFit(fit, sourceSize, viewportSize);
  final destRect = Alignment.center.inscribe(
    fitted.destination,
    Offset.zero & viewportSize,
  );
  if (!destRect.contains(localPosition)) {
    return null;
  }

  // Normalized coordinate inside the visible fitted rect [0..1].
  final destNormX = (localPosition.dx - destRect.left) / destRect.width;
  final destNormY = (localPosition.dy - destRect.top) / destRect.height;

  // Map through the source crop rect (matters when BoxFit.cover crops edges).
  final srcRect = Alignment.center.inscribe(
    fitted.source,
    Offset.zero & sourceSize,
  );
  final srcX = srcRect.left + destNormX * srcRect.width;
  final srcY = srcRect.top + destNormY * srcRect.height;

  return Offset(
    (srcX / srcW).clamp(0.0, 1.0),
    (srcY / srcH).clamp(0.0, 1.0),
  );
}

/// Native libmpv optical disc device & interactive `discnav` command dispatcher.
abstract final class MpvInteractiveDiscNav {
  /// Sets `bluray-device` or `dvd-device` on libmpv before opening `bd://` / `dvd://`.
  static Future<void> configureOpticalDiscDevice(
    Player player,
    OpticalDiscLaunchConfig config,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty(config.mpvDeviceProperty, config.discPath);
    } catch (_) {}
  }

  /// Sends a discrete `discnav` command (`up`, `down`, `left`, `right`, `select`,
  /// `prev`, `menu`, `popup`) to libmpv.
  static Future<void> sendCommand(
    Player player,
    BlurayDiscNavCommand command,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.command(['discnav', command.mpvArg]);
    } catch (_) {}
  }

  /// Sends normalized `[0.0, 1.0]` hover coordinates to libmpv (`discnav mouse-move`).
  static Future<void> sendMouseMove(Player player, Offset normalized) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.command([
        'discnav',
        'mouse-move',
        normalized.dx.clamp(0.0, 1.0).toStringAsFixed(4),
        normalized.dy.clamp(0.0, 1.0).toStringAsFixed(4),
      ]);
    } catch (_) {}
  }

  /// Sends normalized `[0.0, 1.0]` click coordinates to libmpv (`discnav mouse-click`).
  static Future<void> sendMouseClick(Player player, Offset normalized) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.command([
        'discnav',
        'mouse-click',
        normalized.dx.clamp(0.0, 1.0).toStringAsFixed(4),
        normalized.dy.clamp(0.0, 1.0).toStringAsFixed(4),
      ]);
    } catch (_) {}
  }

  /// Queries libmpv's `disc-menu-active` property (true when an interactive
  /// DVD/Blu-ray menu page is currently displayed).
  static Future<bool> queryDiscMenuActive(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return false;
    try {
      final raw = (await platform.getProperty('disc-menu-active'))
          .trim()
          .toLowerCase();
      return raw == 'yes' || raw == 'true' || raw == '1';
    } catch (_) {
      return false;
    }
  }
}

/// Transparent interactive overlay placed directly over the `Video` surface when
/// navigating a native DVD / Blu-ray menu with mouse hover, clicks/taps, and keys.
class DiscMenuInteractiveLayer extends StatefulWidget {
  const DiscMenuInteractiveLayer({
    super.key,
    required this.active,
    required this.discKind,
    required this.videoFit,
    required this.videoWidth,
    required this.videoHeight,
    required this.topPad,
    required this.onMouseMove,
    required this.onMouseClick,
    required this.onDiscNav,
    required this.onOpenTitleList,
    required this.onExitInteractive,
  });

  final bool active;
  final OpticalDiscKind discKind;
  final BoxFit videoFit;
  final int? videoWidth;
  final int? videoHeight;
  final double topPad;
  final ValueChanged<Offset> onMouseMove;
  final ValueChanged<Offset> onMouseClick;
  final ValueChanged<BlurayDiscNavCommand> onDiscNav;
  final VoidCallback onOpenTitleList;
  final VoidCallback onExitInteractive;

  @override
  State<DiscMenuInteractiveLayer> createState() =>
      _DiscMenuInteractiveLayerState();
}

class _DiscMenuInteractiveLayerState extends State<DiscMenuInteractiveLayer> {
  DateTime _lastMoveSent = DateTime.fromMillisecondsSinceEpoch(0);

  void _handleHover(Offset localPos, Size viewport) {
    final now = DateTime.now();
    if (now.difference(_lastMoveSent) < const Duration(milliseconds: 30)) {
      return;
    }
    final norm = mapViewportPointToVideoNormalized(
      localPosition: localPos,
      viewportSize: viewport,
      videoWidth: widget.videoWidth,
      videoHeight: widget.videoHeight,
      fit: widget.videoFit,
    );
    if (norm == null) return;
    _lastMoveSent = now;
    widget.onMouseMove(norm);
  }

  void _handleTapDown(Offset localPos, Size viewport) {
    final norm = mapViewportPointToVideoNormalized(
      localPosition: localPos,
      viewportSize: viewport,
      videoWidth: widget.videoWidth,
      videoHeight: widget.videoHeight,
      fit: widget.videoFit,
    );
    if (norm == null) return;
    widget.onMouseMove(norm);
    widget.onMouseClick(norm);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final isBluray = widget.discKind == OpticalDiscKind.bluray;

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        return Stack(
          fit: StackFit.expand,
          children: [
            MouseRegion(
              key: const Key('disc_menu_interactive_surface'),
              cursor: SystemMouseCursors.click,
              onHover: (ev) => _handleHover(ev.localPosition, viewport),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) =>
                    _handleTapDown(details.localPosition, viewport),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              top: widget.topPad + 64,
              left: FiraSpacing.md,
              right: FiraSpacing.md,
              child: Center(
                child: Material(
                  key: const Key('disc_menu_interactive_banner'),
                  color: FiraPalette.oledBackground.withValues(alpha: 0.86),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    side: BorderSide(
                      color: FiraPalette.darkCinemaCyan.withValues(alpha: 0.55),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: FiraSpacing.xs,
                    ),
                    child: Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xxs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.center,
                      children: [
                        const Icon(
                          Icons.album_rounded,
                          size: 16,
                          color: FiraPalette.darkCinemaCyan,
                        ),
                        Text(
                          zh
                              ? '${isBluray ? '蓝光' : 'DVD'}交互菜单 · 鼠标点击或方向键/回车导航'
                              : '${isBluray ? 'Blu-ray' : 'DVD'} Menu · Click or Arrow/Enter',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        TextButton(
                          key: const Key('disc_menu_banner_top_btn'),
                          onPressed: () =>
                              widget.onDiscNav(BlurayDiscNavCommand.menu),
                          style: TextButton.styleFrom(
                            foregroundColor: FiraPalette.darkCinemaCyan,
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.xs,
                            ),
                            minimumSize: const Size(0, 28),
                          ),
                          child: Text(
                            zh ? '主菜单' : 'Top Menu',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        if (isBluray)
                          TextButton(
                            key: const Key('disc_menu_banner_popup_btn'),
                            onPressed: () =>
                                widget.onDiscNav(BlurayDiscNavCommand.popup),
                            style: TextButton.styleFrom(
                              foregroundColor: FiraPalette.darkFlameGold,
                              padding: const EdgeInsets.symmetric(
                                horizontal: FiraSpacing.xs,
                              ),
                              minimumSize: const Size(0, 28),
                            ),
                            child: Text(
                              zh ? '弹出菜单' : 'Popup',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        TextButton(
                          key: const Key('disc_menu_banner_titles_btn'),
                          onPressed: widget.onOpenTitleList,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white70,
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.xs,
                            ),
                            minimumSize: const Size(0, 28),
                          ),
                          child: Text(
                            zh ? '标题/遥控' : 'Titles',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        IconButton(
                          key: const Key('disc_menu_banner_exit_btn'),
                          tooltip: zh ? '退出菜单鼠标捕获' : 'Release Menu Capture',
                          onPressed: widget.onExitInteractive,
                          iconSize: 16,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 28,
                            minHeight: 28,
                          ),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
