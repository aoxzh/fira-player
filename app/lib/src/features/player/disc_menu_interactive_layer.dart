// Interactive DVD & Blu-ray Disc Menu input bridge (mpv 0.42+ Full HDMV & BD-J parity).
//
// Translates mouse hover, clicks/taps, right-click popup, and keyboard navigation
// into libmpv `discnav` commands (`mouse-move`, `mouse-click`, `up`, `down`, `left`,
// `right`, `select`, `prev`, `menu`, `popup`, `red`/`green`/`yellow`/`blue`), configures
// `bluray-device`, `disc-menu=yes`, `bluray-region`, and `bluray-uo-restriction`, and
// observes `disc-menu-active` in real time so normal playback controls resume automatically
// as soon as the user starts the movie from the disc menu.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import 'bluray_menu_overlay.dart';
import 'bluray_runtime.dart';

/// Supported optical disc formats for native mpv interactive menus.
enum OpticalDiscKind {
  bluray,
  dvd,
}

/// Actionable Blu-ray menu diagnostic issue surfaced from libmpv / libbluray logs.
enum BlurayDiagnosticKind {
  libblurayUnavailable,
  missingJvm,
  missingBdjJar,
  javaTooNewForBdj,
  aacsEncrypted,
  bdplusEncrypted,
}

@immutable
class BlurayDiagnosticAlert {
  const BlurayDiagnosticAlert({
    required this.kind,
    required this.rawMessage,
  });

  final BlurayDiagnosticKind kind;
  final String rawMessage;

  String title(bool zh) => switch (kind) {
    BlurayDiagnosticKind.libblurayUnavailable =>
      zh ? '当前 libmpv 未包含 libbluray 菜单内核' : 'Current libmpv lacks libbluray menu support',
    BlurayDiagnosticKind.missingJvm =>
      zh ? '该原盘为 BD-J 菜单，未检测到 Java (JRE 8–21)' : 'BD-J disc menu requires Java (JRE 8–21)',
    BlurayDiagnosticKind.missingBdjJar =>
      zh ? '缺少 BD-J 桥接组件 (libbluray-j2se.jar)' : 'Missing BD-J JAR (libbluray-j2se.jar)',
    BlurayDiagnosticKind.javaTooNewForBdj =>
      zh ? '本机 Java 版本过高 (Java 24+ 不支持 BD-J)' : 'Java 24+ is incompatible with BD-J menus',
    BlurayDiagnosticKind.aacsEncrypted =>
      zh ? '光盘受 AACS 加密保护，需要解密库或 KEYDB.cfg' : 'Disc is AACS-encrypted (requires libaacs / KEYDB.cfg)',
    BlurayDiagnosticKind.bdplusEncrypted =>
      zh ? '光盘受 BD+ 加密保护，缺少 libbdplus' : 'Disc is BD+-encrypted (missing libbdplus)',
  };

  String detail(bool zh) => switch (kind) {
    BlurayDiagnosticKind.libblurayUnavailable =>
      zh
          ? '请使用内置 LGPL Blu-ray 版 libmpv 或在设置中安装蓝光运行环境。'
          : 'Install the LGPL libbluray-enabled libmpv build in Settings.',
    BlurayDiagnosticKind.missingJvm =>
      zh
          ? '请前往「设置 → 蓝光原盘完整菜单」一键下载官方 Temurin JRE 21 LTS。'
          : 'Open Settings → Blu-ray Full Disc Menu to 1-click install Temurin JRE 21 LTS.',
    BlurayDiagnosticKind.missingBdjJar =>
      zh
          ? '请前往「设置 → 蓝光原盘完整菜单」一键修复 libbluray-j2se 组件。'
          : 'Open Settings → Blu-ray Full Disc Menu to 1-click install libbluray-j2se JARs.',
    BlurayDiagnosticKind.javaTooNewForBdj =>
      zh
          ? 'Java 24/25 移除了 SecurityManager (JEP 486)；请在设置中一键安装 Temurin JRE 21 LTS。'
          : 'Java 24+ removed SecurityManager (JEP 486); 1-click install Temurin JRE 21 LTS in Settings.',
    BlurayDiagnosticKind.aacsEncrypted =>
      zh
          ? '请使用已解密的 BDMV/ISO 原盘，或在设置中配置 KEYDB.cfg 密钥路径。'
          : 'Use a decrypted BDMV/ISO or configure KEYDB.cfg in Settings.',
    BlurayDiagnosticKind.bdplusEncrypted =>
      zh
          ? '请先解密光盘或使用已解密的 BDMV/ISO 备份。'
          : 'Use a decrypted BDMV/ISO backup to access menus.',
  };

  bool get canAutoFixInSettings =>
      kind == BlurayDiagnosticKind.missingJvm ||
      kind == BlurayDiagnosticKind.missingBdjJar ||
      kind == BlurayDiagnosticKind.javaTooNewForBdj;
}

/// Configuration for launching a local optical disc folder (`BDMV` / `VIDEO_TS`)
/// or `.iso` image via libmpv's `bluray-device` / `dvd-device` + `bd://menu` / `dvd://menu`.
@immutable
class OpticalDiscLaunchConfig {
  const OpticalDiscLaunchConfig({
    required this.discPath,
    required this.kind,
    this.interactiveMenu = true,
    this.titleIndex,
    this.fallbackPlayableUri,
    this.fallbackViaProxy = false,
    this.regionCode = BlurayRegionCode.regionA,
    this.bypassUoRestrictions = true,
    this.keyFilePath,
    this.hasHdmvMenu = true,
    this.hasBdjMenu = false,
  });

  final String discPath;
  final OpticalDiscKind kind;
  final bool interactiveMenu;
  final int? titleIndex;
  final String? fallbackPlayableUri;
  final bool fallbackViaProxy;
  final BlurayRegionCode regionCode;
  final bool bypassUoRestrictions;
  final String? keyFilePath;
  final bool hasHdmvMenu;
  final bool hasBdjMenu;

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
    BlurayRegionCode? regionCode,
    bool? bypassUoRestrictions,
    String? keyFilePath,
    bool? hasHdmvMenu,
    bool? hasBdjMenu,
  }) {
    return OpticalDiscLaunchConfig(
      discPath: discPath ?? this.discPath,
      kind: kind ?? this.kind,
      interactiveMenu: interactiveMenu ?? this.interactiveMenu,
      titleIndex: titleIndex ?? this.titleIndex,
      fallbackPlayableUri: fallbackPlayableUri ?? this.fallbackPlayableUri,
      fallbackViaProxy: fallbackViaProxy ?? this.fallbackViaProxy,
      regionCode: regionCode ?? this.regionCode,
      bypassUoRestrictions: bypassUoRestrictions ?? this.bypassUoRestrictions,
      keyFilePath: keyFilePath ?? this.keyFilePath,
      hasHdmvMenu: hasHdmvMenu ?? this.hasHdmvMenu,
      hasBdjMenu: hasBdjMenu ?? this.hasBdjMenu,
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

/// Classifies a libmpv/libbluray log message into a structured diagnostic alert
/// when BD-J, JVM, JAR, AACS, or libbluray fails.
BlurayDiagnosticAlert? classifyMpvBlurayLog(String prefix, String text) {
  final msg = text.trim();
  if (msg.isEmpty) return null;
  final lower = msg.toLowerCase();
  final prefLower = prefix.toLowerCase();
  final isDiscLog =
      prefLower.contains('bd') ||
      prefLower.contains('bluray') ||
      prefLower.contains('stream') ||
      lower.contains('bluray') ||
      lower.contains('bd-j') ||
      lower.contains('bdj') ||
      lower.contains('aacs') ||
      lower.contains('implsetsecuritymanager');
  if (!isDiscLog) return null;

  if (lower.contains('implsetsecuritymanager') ||
      lower.contains('failed initializing securitymanager')) {
    return BlurayDiagnosticAlert(
      kind: BlurayDiagnosticKind.javaTooNewForBdj,
      rawMessage: msg,
    );
  }
  if (lower.contains('no java vm was found') ||
      lower.contains('failed to load jvm library')) {
    return BlurayDiagnosticAlert(
      kind: BlurayDiagnosticKind.missingJvm,
      rawMessage: msg,
    );
  }
  if (lower.contains('libbluray-j2se') &&
      (lower.contains('missing') || lower.contains('not found'))) {
    return BlurayDiagnosticAlert(
      kind: BlurayDiagnosticKind.missingBdjJar,
      rawMessage: msg,
    );
  }
  if (lower.contains('bd-j support is unusable') ||
      lower.contains('failed to load libbluray.jar')) {
    return BlurayDiagnosticAlert(
      kind: BlurayDiagnosticKind.missingBdjJar,
      rawMessage: msg,
    );
  }
  if (lower.contains('aacs encryption detected') ||
      lower.contains('aacs error:')) {
    return BlurayDiagnosticAlert(
      kind: BlurayDiagnosticKind.aacsEncrypted,
      rawMessage: msg,
    );
  }
  if (lower.contains('bd+ encryption detected') ||
      lower.contains('cannot decrypt bd+')) {
    return BlurayDiagnosticAlert(
      kind: BlurayDiagnosticKind.bdplusEncrypted,
      rawMessage: msg,
    );
  }
  if (lower.contains('no protocol handler found') && lower.contains('bd://')) {
    return BlurayDiagnosticAlert(
      kind: BlurayDiagnosticKind.libblurayUnavailable,
      rawMessage: msg,
    );
  }
  return null;
}

/// Parses libmpv's `disc-menu-active` string value into a nullable boolean.
bool? parseMpvBoolProperty(String raw) {
  final clean = raw.trim().toLowerCase();
  if (clean == 'yes' || clean == 'true' || clean == '1') return true;
  if (clean == 'no' || clean == 'false' || clean == '0') return false;
  return null;
}

/// Native libmpv optical disc device & interactive `discnav` command dispatcher.
abstract final class MpvInteractiveDiscNav {
  /// Configures `bluray-device` / `dvd-device`, `disc-menu`, `bluray-region`,
  /// `bluray-uo-restriction`, and optional `bluray-key-file` before opening `bd://menu`.
  static Future<void> configureOpticalDiscDevice(
    Player player,
    OpticalDiscLaunchConfig config,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    Future<void> safeSet(String key, String value) async {
      try {
        await platform.setProperty(key, value);
      } catch (_) {}
    }

    await safeSet(config.mpvDeviceProperty, config.discPath);
    await safeSet('disc-menu', config.interactiveMenu ? 'yes' : 'no');
    if (config.kind == OpticalDiscKind.bluray) {
      await safeSet('bluray-region', config.regionCode.mpvValue);
      await safeSet(
        'bluray-uo-restriction',
        config.bypassUoRestrictions ? 'disabled' : 'auto',
      );
      final keyFile = config.keyFilePath?.trim() ?? '';
      if (keyFile.isNotEmpty) {
        await safeSet('bluray-key-file', keyFile);
      }
    }
  }

  /// Queries libmpv's `protocol-list` to verify whether `libbluray` (`bd`/`bluray`)
  /// is compiled into the active native library and caches the result.
  static Future<bool> probeLibbluraySupport(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return false;
    try {
      final raw = (await platform.getProperty('protocol-list')).toLowerCase();
      final tokens = raw.split(',').map((s) => s.trim()).toSet();
      final supported = tokens.contains('bd') || tokens.contains('bluray');
      BlurayRuntimeManager.instance.recordLiveLibblurayProbe(supported);
      return supported;
    } catch (_) {
      return false;
    }
  }

  /// Observes libmpv's `disc-menu-active` property in real time and invokes [onChanged]
  /// whenever the Blu-ray/DVD VM enters or leaves an interactive menu / popup page.
  /// Returns a cleanup callback that unobserves the property safely.
  static Future<Future<void> Function()> observeDiscMenuActive(
    Player player,
    void Function(bool active) onChanged,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) {
      return () async {};
    }
    try {
      await platform.observeProperty('disc-menu-active', (raw) async {
        final parsed = parseMpvBoolProperty(raw);
        if (parsed != null) onChanged(parsed);
      });
      return () async {
        try {
          await platform.unobserveProperty('disc-menu-active');
        } catch (_) {}
      };
    } catch (_) {
      return () async {};
    }
  }

  /// Sends a discrete `discnav` command (`up`, `down`, `left`, `right`, `select`,
  /// `prev`, `menu`, `popup`, `red`, `green`, `yellow`, `blue`, etc.) to libmpv.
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
      final raw = await platform.getProperty('disc-menu-active');
      return parseMpvBoolProperty(raw) ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// Transparent interactive overlay placed directly over the `Video` surface when
/// navigating a native DVD / Blu-ray menu (HDMV & BD-J) with mouse hover,
/// left-click select, right-click popup, BD-J color keys, and keyboard navigation.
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
    this.isBdj = false,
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
  final bool isBdj;

  @override
  State<DiscMenuInteractiveLayer> createState() =>
      _DiscMenuInteractiveLayerState();
}

class _DiscMenuInteractiveLayerState extends State<DiscMenuInteractiveLayer> {
  DateTime _lastMoveSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _bannerCollapsed = false;
  bool _showColorKeys = false;

  void _handleHover(Offset localPos, Size viewport) {
    final now = DateTime.now();
    if (now.difference(_lastMoveSent) < const Duration(milliseconds: 24)) {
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
                onSecondaryTap: isBluray
                    ? () => widget.onDiscNav(BlurayDiscNavCommand.popup)
                    : null,
                child: const SizedBox.expand(),
              ),
            ),
            if (_bannerCollapsed)
              Positioned(
                top: widget.topPad + 14,
                right: FiraSpacing.md,
                child: Material(
                  color: FiraPalette.oledBackground.withValues(alpha: 0.72),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    side: BorderSide(
                      color: FiraPalette.darkCinemaCyan.withValues(alpha: 0.45),
                    ),
                  ),
                  child: InkWell(
                    key: const Key('disc_menu_banner_expand_btn'),
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    onTap: () => setState(() => _bannerCollapsed = false),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.sm + 2,
                        vertical: FiraSpacing.xs + 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.album_rounded,
                            size: 15,
                            color: FiraPalette.darkCinemaCyan,
                          ),
                          const SizedBox(width: FiraSpacing.xs),
                          Text(
                            zh ? '光盘菜单栏' : 'Disc Bar',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            else
              Positioned(
                top: widget.topPad + 16,
                left: FiraSpacing.md,
                right: FiraSpacing.md,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Material(
                        key: const Key('disc_menu_interactive_banner'),
                        color: FiraPalette.oledBackground.withValues(alpha: 0.82),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(FiraRadius.pill),
                          side: BorderSide(
                            color: FiraPalette.darkCinemaCyan.withValues(
                              alpha: 0.50,
                            ),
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
                                    ? '${isBluray ? (widget.isBdj ? 'BD-J / HDMV 蓝光菜单' : '蓝光原盘菜单') : 'DVD 菜单'} · 鼠标点击或方向键/回车导航'
                                    : '${isBluray ? (widget.isBdj ? 'BD-J / HDMV Menu' : 'Blu-ray Menu') : 'DVD Menu'} · Click or Arrow/Enter',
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
                                  onPressed: () => widget.onDiscNav(
                                    BlurayDiscNavCommand.popup,
                                  ),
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
                              if (isBluray)
                                TextButton(
                                  key: const Key('disc_menu_banner_colors_btn'),
                                  onPressed: () => setState(
                                    () => _showColorKeys = !_showColorKeys,
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.white70,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: FiraSpacing.xs,
                                    ),
                                    minimumSize: const Size(0, 28),
                                  ),
                                  child: Text(
                                    zh ? '彩键' : 'Colors',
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
                                key: const Key('disc_menu_banner_collapse_btn'),
                                tooltip: zh ? '收起菜单栏（不遮挡原盘画面）' : 'Hide Bar',
                                onPressed: () =>
                                    setState(() => _bannerCollapsed = true),
                                iconSize: 16,
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                icon: const Icon(
                                  Icons.keyboard_arrow_up_rounded,
                                  color: Colors.white70,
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
                      if (_showColorKeys && isBluray) ...[
                        const SizedBox(height: FiraSpacing.xs),
                        Material(
                          color: FiraPalette.oledBackground.withValues(
                            alpha: 0.82,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(FiraRadius.pill),
                            side: const BorderSide(
                              color: FiraPalette.hairlineBorder,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.sm,
                              vertical: FiraSpacing.xxs,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final item in [
                                  (
                                    const Key('disc_menu_color_red_btn'),
                                    BlurayDiscNavCommand.red,
                                    'F1',
                                    FiraPalette.darkDanger,
                                  ),
                                  (
                                    const Key('disc_menu_color_green_btn'),
                                    BlurayDiscNavCommand.green,
                                    'F2',
                                    Colors.green,
                                  ),
                                  (
                                    const Key('disc_menu_color_yellow_btn'),
                                    BlurayDiscNavCommand.yellow,
                                    'F3',
                                    FiraPalette.darkFlameGold,
                                  ),
                                  (
                                    const Key('disc_menu_color_blue_btn'),
                                    BlurayDiscNavCommand.blue,
                                    'F4',
                                    FiraPalette.darkCinemaCyan,
                                  ),
                                ])
                                  TextButton.icon(
                                    key: item.$1,
                                    onPressed: () => widget.onDiscNav(item.$2),
                                    icon: Icon(
                                      Icons.circle,
                                      size: 11,
                                      color: item.$4,
                                    ),
                                    label: Text(
                                      item.$3,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                      ),
                                    ),
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(0, 28),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: FiraSpacing.xs + 2,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
