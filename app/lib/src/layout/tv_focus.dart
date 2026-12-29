// TV 10-Foot 模式与 D-Pad 遥控焦点系统（PRD 4.5.3）。
//
// 提供：
// 1. [UiProfile]（mobile / tablet / desktop / tv）自动解析与用户显式覆写；
// 2. [TvFocusableCard] 弹簧缩放 + 烈焰橙/熔岩金焦点发光框 + 自动滚动居中 + D-Pad 激活；
// 3. [TvNavRail] 10-foot 左侧图标轨，支持方向键在导航轨与主内容舞台之间无缝穿梭。

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// 终端 UI 形态档位。
enum UiProfile {
  mobile,
  tablet,
  desktop,
  tv;

  bool get isTv => this == UiProfile.tv;
  bool get isDesktop => this == UiProfile.desktop;
  bool get isTouchFirst => this == UiProfile.mobile || this == UiProfile.tablet;

  /// 获得焦点时的推荐放大倍率。
  double get focusScale => isTv ? 1.06 : 1.02;

  /// 页面水平安全边距（来自 tokens.dart）。
  double get horizontalGutter => switch (this) {
    UiProfile.mobile => FiraSpacing.pageGutter,
    UiProfile.tablet => FiraSpacing.xl,
    UiProfile.desktop => FiraSpacing.pageGutterDesktop,
    UiProfile.tv => FiraSpacing.xxxl,
  };
}

/// 响应式 + 平台 + 用户覆写综合解析器。
abstract final class UiProfileResolver {
  /// 根据视口尺寸、目标平台、TV 硬件提示及用户手动覆写计算最终 [UiProfile]。
  static UiProfile resolve({
    required Size viewportSize,
    TargetPlatform? platform,
    UiProfile? userOverride,
    bool isTelevisionHint = false,
    bool hasTouchScreen = true,
  }) {
    if (userOverride != null) return userOverride;
    if (isTelevisionHint) return UiProfile.tv;

    final resolvedPlatform = platform ?? defaultTargetPlatform;
    final isLargeLandscape =
        viewportSize.width >= 960 &&
        viewportSize.height >= 540 &&
        viewportSize.width > viewportSize.height;

    if (!hasTouchScreen &&
        isLargeLandscape &&
        (resolvedPlatform == TargetPlatform.android ||
            resolvedPlatform == TargetPlatform.fuchsia)) {
      return UiProfile.tv;
    }

    switch (resolvedPlatform) {
      case TargetPlatform.windows:
      case TargetPlatform.macOS:
      case TargetPlatform.linux:
        return UiProfile.desktop;
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.fuchsia:
        return viewportSize.shortestSide >= 600
            ? UiProfile.tablet
            : UiProfile.mobile;
    }
  }
}

/// 用户显式 UI 形态覆写状态（null 表示自动检测，[UiProfile.tv] 表示强制 TV 10-foot 模式）。
class UiProfileOverrideNotifier extends Notifier<UiProfile?> {
  @override
  UiProfile? build() => null;

  void setOverride(UiProfile? profile) => state = profile;

  void toggleTvMode() {
    state = state == UiProfile.tv ? null : UiProfile.tv;
  }
}

final uiProfileOverrideProvider =
    NotifierProvider<UiProfileOverrideNotifier, UiProfile?>(
      UiProfileOverrideNotifier.new,
    );

/// Android TV hardware detector bridging the frozen native MethodChannel
/// `'fira.player/android_device_controls'` -> `'isAndroidTv'`.
///
/// Safely returns `false` on non-Android platforms, Web, and unit/widget tests
/// where no native handler is registered.
abstract final class AndroidTvDeviceDetector {
  static const String channelName = 'fira.player/android_device_controls';
  static const String isAndroidTvMethod = 'isAndroidTv';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  static Future<bool> isAndroidTv({
    MethodChannel? channel,
    TargetPlatform? platform,
    bool? isWeb,
  }) async {
    if (isWeb ?? kIsWeb) return false;
    final resolvedPlatform = platform ?? defaultTargetPlatform;
    if (resolvedPlatform != TargetPlatform.android) return false;
    try {
      final result = await (channel ?? defaultChannel).invokeMethod<bool>(
        isAndroidTvMethod,
      );
      return result == true;
    } catch (_) {
      return false;
    }
  }
}

/// Asynchronous platform probe indicating whether the current device is an
/// Android TV / Leanback television host.
final androidTvHintProvider = FutureProvider<bool>(
  (ref) => AndroidTvDeviceDetector.isAndroidTv(),
);

/// 在 Widget 树中向后代广播当前生效的 [UiProfile]。
class UiProfileScope extends InheritedWidget {
  const UiProfileScope({
    super.key,
    required this.profile,
    required super.child,
  });

  final UiProfile profile;

  static UiProfile? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<UiProfileScope>()
        ?.profile;
  }

  static UiProfile of(BuildContext context) {
    final scoped = maybeOf(context);
    if (scoped != null) return scoped;
    final size = MediaQuery.maybeSizeOf(context) ?? const Size(1280, 720);
    return UiProfileResolver.resolve(
      viewportSize: size,
      platform: Theme.of(context).platform,
    );
  }

  @override
  bool updateShouldNotify(UiProfileScope oldWidget) =>
      oldWidget.profile != profile;
}

extension UiProfileContext on BuildContext {
  UiProfile get uiProfile => UiProfileScope.of(this);
}

bool _isActivateKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.gameButtonA;
}

/// 10-Foot 遥控器可聚焦卡片。
///
/// 具备：
/// - 弹簧缩放动效（遵守系统减少动效设置）；
/// - 来自 `tokens.dart` 的 `accent` 或 `flameGold` 发光聚焦环；
/// - 获焦时自动通过 `Scrollable.ensureVisible` 居中展示；
/// - 响应 D-Pad Select / Enter / Space / GameButtonA 与点击激活。
class TvFocusableCard extends StatefulWidget {
  const TvFocusableCard({
    super.key,
    required this.child,
    this.onActivate,
    this.onLongPress,
    this.onFocusChange,
    this.focusNode,
    this.autofocus = false,
    this.borderRadius = FiraRadius.posterGrid,
    this.focusedScale = 1.06,
    this.useGoldRing = false,
    this.ensureVisibleOnFocus = true,
    this.scrollAlignment = 0.5,
    this.padding = EdgeInsets.zero,
    this.semanticLabel,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onActivate;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final bool autofocus;
  final double borderRadius;
  final double focusedScale;
  final bool useGoldRing;
  final bool ensureVisibleOnFocus;
  final double scrollAlignment;
  final EdgeInsetsGeometry padding;
  final String? semanticLabel;
  final bool enabled;

  @override
  State<TvFocusableCard> createState() => _TvFocusableCardState();
}

class _TvFocusableCardState extends State<TvFocusableCard> {
  FocusNode? _ownedFocusNode;
  bool _focused = false;
  bool _hovered = false;

  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focused = _effectiveFocusNode.hasFocus;
  }

  @override
  void didUpdateWidget(covariant TvFocusableCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      if (oldWidget.focusNode == null) {
        _ownedFocusNode?.dispose();
        _ownedFocusNode = null;
      }
      _focused = _effectiveFocusNode.hasFocus;
    }
  }

  @override
  void dispose() {
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  void _handleFocusChanged(bool hasFocus) {
    if (_focused != hasFocus) {
      setState(() => _focused = hasFocus);
    }
    widget.onFocusChange?.call(hasFocus);
    if (hasFocus && widget.ensureVisibleOnFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (Scrollable.maybeOf(context) == null) return;
        Scrollable.ensureVisible(
          context,
          alignment: widget.scrollAlignment,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : FiraDurations.normal,
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!widget.enabled) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      if (widget.onActivate != null && _isActivateKey(event.logicalKey)) {
        widget.onActivate!.call();
        return KeyEventResult.handled;
      }
      if (widget.onLongPress != null &&
          (event.logicalKey == LogicalKeyboardKey.contextMenu ||
              event.logicalKey == LogicalKeyboardKey.info)) {
        widget.onLongPress!.call();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _handleTap() {
    if (!widget.enabled) return;
    if (!_effectiveFocusNode.hasFocus) {
      _effectiveFocusNode.requestFocus();
    }
    widget.onActivate?.call();
  }

  void _handleLongPress() {
    if (!widget.enabled) return;
    if (!_effectiveFocusNode.hasFocus) {
      _effectiveFocusNode.requestFocus();
    }
    widget.onLongPress?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion ? Duration.zero : FiraDurations.fast;
    final ringColor = widget.useGoldRing ? colors.flameGold : colors.accent;
    final activeScale = _focused
        ? widget.focusedScale
        : (_hovered ? 1.02 : 1.0);
    final radius = BorderRadius.circular(widget.borderRadius);

    return Semantics(
      button: widget.onActivate != null,
      enabled: widget.enabled,
      focused: _focused,
      label: widget.semanticLabel,
      child: Focus(
        focusNode: _effectiveFocusNode,
        autofocus: widget.autofocus,
        canRequestFocus: widget.enabled,
        onFocusChange: _handleFocusChanged,
        onKeyEvent: _handleKeyEvent,
        child: MouseRegion(
          cursor: widget.enabled && widget.onActivate != null
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onActivate != null ? _handleTap : null,
            onLongPress: widget.onLongPress != null ? _handleLongPress : null,
            child: AnimatedScale(
              scale: activeScale,
              duration: duration,
              curve: Curves.easeOutBack,
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                padding: widget.padding,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: _focused
                        ? ringColor
                        : (_hovered
                              ? colors.outline
                              : colors.outline.withValues(alpha: 0)),
                    width: _focused ? 2.5 : 1.0,
                  ),
                  boxShadow: _focused
                      ? [
                          BoxShadow(
                            color: ringColor.withValues(alpha: 0.42),
                            blurRadius: 18,
                            spreadRadius: 1,
                          ),
                        ]
                      : const [],
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 10-Foot 左侧图标轨目的地模型。
@immutable
class TvNavDestination {
  const TvNavDestination({
    required this.icon,
    required this.label,
    this.selectedIcon,
    this.badge,
  });

  final IconData icon;
  final IconData? selectedIcon;
  final String label;
  final String? badge;
}

/// 10-Foot 左侧图标轨 + 主内容舞台（支持 D-Pad 左右穿梭与获焦展开）。
class TvNavRail extends StatefulWidget {
  const TvNavRail({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.child,
    this.header,
    this.footer,
    this.collapsedWidth = 84,
    this.expandedWidth = 228,
    this.expandOnFocus = true,
  });

  final List<TvNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Widget child;
  final Widget? header;
  final Widget? footer;
  final double collapsedWidth;
  final double expandedWidth;
  final bool expandOnFocus;

  @override
  State<TvNavRail> createState() => _TvNavRailState();
}

class _TvNavRailState extends State<TvNavRail> {
  final FocusScopeNode _railScopeNode = FocusScopeNode(
    debugLabel: 'TvNavRailScope',
  );
  final FocusScopeNode _headerScopeNode = FocusScopeNode(
    debugLabel: 'TvNavRailHeaderScope',
  );
  final FocusScopeNode _stageScopeNode = FocusScopeNode(
    debugLabel: 'TvNavStageScope',
  );
  late List<FocusNode> _itemNodes;
  bool _railHasFocus = false;

  @override
  void initState() {
    super.initState();
    _itemNodes = _buildNodes(widget.destinations.length);
  }

  @override
  void didUpdateWidget(covariant TvNavRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.destinations.length != widget.destinations.length) {
      for (final node in _itemNodes) {
        node.dispose();
      }
      _itemNodes = _buildNodes(widget.destinations.length);
    }
  }

  List<FocusNode> _buildNodes(int count) => List<FocusNode>.generate(
    count,
    (index) => FocusNode(debugLabel: 'TvNavRailItem_$index'),
  );

  @override
  void dispose() {
    for (final node in _itemNodes) {
      node.dispose();
    }
    _headerScopeNode.dispose();
    _railScopeNode.dispose();
    _stageScopeNode.dispose();
    super.dispose();
  }

  void _focusSelectedRailItem() {
    if (_itemNodes.isEmpty) return;
    final idx = widget.selectedIndex.clamp(0, _itemNodes.length - 1);
    _itemNodes[idx].requestFocus();
  }

  void _focusStage() {
    _stageScopeNode.requestFocus();
    if (_stageScopeNode.focusedChild == null) {
      _stageScopeNode.nextFocus();
    }
  }

  bool _focusHeader() {
    if (widget.header == null) return false;
    final focusable = _headerScopeNode.traversalDescendants.where(
      (n) => n.canRequestFocus && !n.skipTraversal,
    );
    if (focusable.isEmpty) return false;
    focusable.first.requestFocus();
    return true;
  }

  KeyEventResult _handleHeaderKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown && _itemNodes.isNotEmpty) {
      _itemNodes.first.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _focusStage();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleRailKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      _focusStage();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && index + 1 < _itemNodes.length) {
      _itemNodes[index + 1].requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (index > 0) {
        _itemNodes[index - 1].requestFocus();
        return KeyEventResult.handled;
      }
      if (_focusHeader()) {
        return KeyEventResult.handled;
      }
    }
    if (_isActivateKey(key)) {
      widget.onDestinationSelected(index);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleStageKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      final movedInsideStage =
          _stageScopeNode.focusedChild?.focusInDirection(
            TraversalDirection.left,
          ) ??
          false;
      if (!movedInsideStage) {
        _focusSelectedRailItem();
      }
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack) &&
        !_railHasFocus) {
      _focusSelectedRailItem();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final theme = Theme.of(context);
    final expanded = widget.expandOnFocus && _railHasFocus;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Row(
      children: [
        FocusScope(
          node: _railScopeNode,
          onFocusChange: (hasFocus) {
            if (_railHasFocus != hasFocus) {
              setState(() => _railHasFocus = hasFocus);
            }
          },
          child: AnimatedContainer(
            duration: reduceMotion ? Duration.zero : FiraDurations.fast,
            curve: Curves.easeOutCubic,
            width: expanded ? widget.expandedWidth : widget.collapsedWidth,
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(
                right: BorderSide(
                  color: _railHasFocus
                      ? colors.accent.withValues(alpha: 0.5)
                      : colors.outline,
                ),
              ),
            ),
            child: SafeArea(
              right: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: FiraSpacing.lg,
                  horizontal: FiraSpacing.sm,
                ),
                child: Column(
                  children: [
                    if (widget.header != null) ...[
                      FocusScope(
                        node: _headerScopeNode,
                        onKeyEvent: _handleHeaderKey,
                        child: widget.header!,
                      ),
                      const SizedBox(height: FiraSpacing.xl),
                    ],
                    Expanded(
                      child: ListView.separated(
                        itemCount: widget.destinations.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: FiraSpacing.sm),
                        itemBuilder: (context, index) {
                          final destination = widget.destinations[index];
                          final selected = index == widget.selectedIndex;
                          return _TvNavRailTile(
                            destination: destination,
                            selected: selected,
                            expanded: expanded,
                            focusNode: _itemNodes[index],
                            onTap: () => widget.onDestinationSelected(index),
                            onKeyEvent: (_, event) =>
                                _handleRailKey(index, event),
                          );
                        },
                      ),
                    ),
                    if (widget.footer != null) ...[
                      const SizedBox(height: FiraSpacing.md),
                      widget.footer!,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: FocusScope(
            node: _stageScopeNode,
            onKeyEvent: _handleStageKey,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

class _TvNavRailTile extends StatefulWidget {
  const _TvNavRailTile({
    required this.destination,
    required this.selected,
    required this.expanded,
    required this.focusNode,
    required this.onTap,
    required this.onKeyEvent,
  });

  final TvNavDestination destination;
  final bool selected;
  final bool expanded;
  final FocusNode focusNode;
  final VoidCallback onTap;
  final FocusOnKeyEventCallback onKeyEvent;

  @override
  State<_TvNavRailTile> createState() => _TvNavRailTileState();
}

class _TvNavRailTileState extends State<_TvNavRailTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final iconColor = _focused
        ? colors.flameGold
        : (widget.selected ? colors.accent : colors.onSurfaceVariant);

    return Semantics(
      button: true,
      selected: widget.selected,
      focused: _focused,
      label: widget.destination.label,
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (focused) => setState(() => _focused = focused),
        onKeyEvent: widget.onKeyEvent,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            widget.focusNode.requestFocus();
            widget.onTap();
          },
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : FiraDurations.fast,
            height: FiraSizes.touchTargetMin + 4,
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md),
            decoration: BoxDecoration(
              color: _focused
                  ? colors.accentSoft
                  : (widget.selected
                        ? colors.surfaceVariant
                        : Colors.transparent),
              borderRadius: BorderRadius.circular(FiraRadius.button),
              border: Border.all(
                color: _focused
                    ? colors.flameGold
                    : (widget.selected
                          ? colors.accent.withValues(alpha: 0.45)
                          : Colors.transparent),
                width: _focused ? 2 : 1,
              ),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: colors.flameGold.withValues(alpha: 0.32),
                        blurRadius: 14,
                      ),
                    ]
                  : const [],
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showLabel = widget.expanded && constraints.maxWidth >= 108;
                return Row(
                  mainAxisAlignment: showLabel
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    Icon(
                      widget.selected
                          ? (widget.destination.selectedIcon ??
                                widget.destination.icon)
                          : widget.destination.icon,
                      color: iconColor,
                      size: 24,
                    ),
                    if (showLabel) ...[
                      const SizedBox(width: FiraSpacing.md),
                      Expanded(
                        child: Text(
                          widget.destination.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: widget.selected || _focused
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: _focused || widget.selected
                                ? Theme.of(context).colorScheme.onSurface
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (widget.destination.badge != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.xs + 2,
                            vertical: FiraSpacing.xxs,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accent,
                            borderRadius: BorderRadius.circular(FiraRadius.pill),
                          ),
                          child: Text(
                            widget.destination.badge!,
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.onAccent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
