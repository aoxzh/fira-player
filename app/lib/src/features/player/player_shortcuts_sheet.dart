// Interactive Custom Hotkey Recorder & Keyboard Shortcuts Liquid Glass Dialog (GAP-07a, Plezy/IINA parity).
// Clicking any shortcut row enters live key capture with conflict detection, single-key clear/reset, and Reset All.
// Strictly obeys UI_DESIGN_SPEC.md: zero hardcoded hex colors, 4-locale switch (en / zh / zh-Hant / ja).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'player_hotkey_bindings.dart';

export 'player_hotkey_bindings.dart';

@immutable
class _ShortcutsUiCopy {
  const _ShortcutsUiCopy._({
    required this.title,
    required this.subtitle,
    required this.pressKeyPrompt,
    required this.resetAll,
    required this.resetSingleTooltip,
    required this.clearSingleTooltip,
    required this.closeTooltip,
    required this.conflictPrefix,
    required this.replaceConflict,
    required this.cancel,
    required this.unboundLabel,
    required this.footerTip,
  });

  final String title;
  final String subtitle;
  final String pressKeyPrompt;
  final String resetAll;
  final String resetSingleTooltip;
  final String clearSingleTooltip;
  final String closeTooltip;
  final String conflictPrefix;
  final String replaceConflict;
  final String cancel;
  final String unboundLabel;
  final String footerTip;

  static _ShortcutsUiCopy of(Locale locale) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => const _ShortcutsUiCopy._(
        title: '播放器快捷鍵設定',
        subtitle: '點擊任一快捷鍵即可重新錄製 · 支援衝突偵測與一鍵重設',
        pressKeyPrompt: '請按新鍵…',
        resetAll: '全部重設',
        resetSingleTooltip: '重設為預設按鍵',
        clearSingleTooltip: '清除此快捷鍵',
        closeTooltip: '關閉',
        conflictPrefix: '按鍵衝突：已指派給',
        replaceConflict: '覆寫指派',
        cancel: '取消',
        unboundLabel: '未指派',
        footerTip: '提示：點擊任意功能列並按下鍵盤組合鍵即可改綁；設定將自動儲存並即時生效。',
      ),
      'zh' => const _ShortcutsUiCopy._(
        title: '播放器快捷键设置',
        subtitle: '点击任一快捷键即可重新录制 · 支持冲突检测与一键重置',
        pressKeyPrompt: '请按新键…',
        resetAll: '全部重置',
        resetSingleTooltip: '重置为默认按键',
        clearSingleTooltip: '清除此快捷键',
        closeTooltip: '关闭',
        conflictPrefix: '按键冲突：已绑定给',
        replaceConflict: '覆盖绑定',
        cancel: '取消',
        unboundLabel: '未绑定',
        footerTip: '提示：点击任意功能行并按下键盘组合键即可改绑；修改会自动保存并立即生效。',
      ),
      'ja' => const _ShortcutsUiCopy._(
        title: 'キーボードショートカット',
        subtitle: '行をクリックしてキーを再割り当て · 競合チェック対応',
        pressKeyPrompt: 'キー入力…',
        resetAll: 'すべてリセット',
        resetSingleTooltip: 'デフォルトに戻す',
        clearSingleTooltip: '割り当て解除',
        closeTooltip: '閉じる',
        conflictPrefix: '競合しています：現在の割り当て先',
        replaceConflict: '上書きする',
        cancel: 'キャンセル',
        unboundLabel: '未設定',
        footerTip: 'ヒント：任意の項目をクリックしてキーを押すと即座に保存・反映されます。',
      ),
      _ => const _ShortcutsUiCopy._(
        title: 'Keyboard Shortcuts',
        subtitle: 'Click any row to record a new key · Live conflict detection',
        pressKeyPrompt: 'Press key…',
        resetAll: 'Reset All',
        resetSingleTooltip: 'Reset to default',
        clearSingleTooltip: 'Clear shortcut',
        closeTooltip: 'Close',
        conflictPrefix: 'Conflict: already bound to',
        replaceConflict: 'Replace',
        cancel: 'Cancel',
        unboundLabel: 'Unbound',
        footerTip:
            'Tip: Click any shortcut row and press a key or combo to rebind; changes save automatically.',
      ),
    };
  }
}

/// Presents the interactive Liquid Glass Keyboard Shortcuts & Hotkey Recorder dialog.
/// Signature kept backwards-compatible so Settings and Player can both invoke it directly.
Future<void> showPlayerShortcutsDialog(BuildContext context) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: FiraPalette.oledBackground.withValues(alpha: 0.62),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : FiraDurations.fast,
    pageBuilder: (ctx, _, _) => SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          child: PlayerShortcutsSheet(
            onClose: () => Navigator.of(ctx).maybePop(),
          ),
        ),
      ),
    ),
    transitionBuilder: (ctx, anim, _, child) {
      if (MediaQuery.disableAnimationsOf(ctx)) return child;
      final scale = Tween<double>(begin: 0.94, end: 1.0).animate(
        CurvedAnimation(parent: anim, curve: FiraSprings.fastSpatialCurve),
      );
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(scale: scale, child: child),
      );
    },
  );
}

/// Interactive Liquid Glass Keyboard Shortcuts & Custom Hotkey Recorder card.
class PlayerShortcutsSheet extends ConsumerStatefulWidget {
  const PlayerShortcutsSheet({
    super.key,
    this.onClose,
    this.groups = kPlayerShortcutGroups,
    this.initialBindings,
    this.onBindingsChanged,
  });

  final VoidCallback? onClose;
  final List<PlayerShortcutGroup> groups;

  /// Optional standalone bindings for isolated widget tests / previews.
  /// When omitted, automatically reads & persists via [playerHotkeyBindingsProvider].
  final PlayerHotkeyBindings? initialBindings;
  final ValueChanged<PlayerHotkeyBindings>? onBindingsChanged;

  @override
  ConsumerState<PlayerShortcutsSheet> createState() =>
      _PlayerShortcutsSheetState();
}

class _PlayerShortcutsSheetState extends ConsumerState<PlayerShortcutsSheet> {
  final FocusNode _recorderFocusNode = FocusNode(debugLabel: 'hotkey_recorder');
  PlayerHotkeyBindings? _localBindings;
  PlayerHotkeyAction? _recordingAction;
  String? _pendingConflictSpec;
  PlayerHotkeyAction? _pendingConflictOwner;

  bool get _isStandalone =>
      widget.initialBindings != null || widget.onBindingsChanged != null;

  @override
  void initState() {
    super.initState();
    if (_isStandalone) {
      _localBindings = widget.initialBindings ?? const PlayerHotkeyBindings();
    } else {
      unawaited(ref.read(playerHotkeyBindingsProvider.notifier).ensureLoaded());
    }
  }

  @override
  void dispose() {
    _recorderFocusNode.dispose();
    super.dispose();
  }

  PlayerHotkeyBindings _currentBindings() {
    if (_isStandalone) {
      return _localBindings ?? const PlayerHotkeyBindings();
    }
    return ref.watch(playerHotkeyBindingsProvider);
  }

  void _commitBindings(PlayerHotkeyBindings next) {
    if (_isStandalone) {
      setState(() {
        _localBindings = next;
        _recordingAction = null;
        _pendingConflictSpec = null;
        _pendingConflictOwner = null;
      });
      widget.onBindingsChanged?.call(next);
      return;
    }
    setState(() {
      _recordingAction = null;
      _pendingConflictSpec = null;
      _pendingConflictOwner = null;
    });
    unawaited(
      ref.read(playerHotkeyBindingsProvider.notifier).updateBindings(next),
    );
  }

  void _startRecording(PlayerHotkeyAction action) {
    setState(() {
      _recordingAction = action;
      _pendingConflictSpec = null;
      _pendingConflictOwner = null;
    });
    _recorderFocusNode.requestFocus();
  }

  void _cancelRecording() {
    setState(() {
      _recordingAction = null;
      _pendingConflictSpec = null;
      _pendingConflictOwner = null;
    });
  }

  KeyEventResult _handleRecorderKey(FocusNode _, KeyEvent event) {
    if (_recordingAction == null) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.handled;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _cancelRecording();
      return KeyEventResult.handled;
    }

    final captured = keySpecFromKeyEvent(event);
    if (captured == null) return KeyEventResult.handled;

    final action = _recordingAction!;
    final current = _isStandalone
        ? (_localBindings ?? const PlayerHotkeyBindings())
        : ref.read(playerHotkeyBindingsProvider);
    final conflict = current.findConflict(action, captured);
    if (conflict != null) {
      setState(() {
        _pendingConflictSpec = captured;
        _pendingConflictOwner = conflict;
      });
      return KeyEventResult.handled;
    }

    _commitBindings(current.withBinding(action, captured));
    return KeyEventResult.handled;
  }

  void _confirmReplaceConflict() {
    final action = _recordingAction;
    final spec = _pendingConflictSpec;
    if (action == null || spec == null) return;
    final current = _isStandalone
        ? (_localBindings ?? const PlayerHotkeyBindings())
        : ref.read(playerHotkeyBindingsProvider);
    _commitBindings(
      current.withBinding(action, spec, clearConflicts: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final copy = _ShortcutsUiCopy.of(locale);
    final bindings = _currentBindings();
    final colors = context.firaColors;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenSize = MediaQuery.sizeOf(context);
    final maxW = (screenSize.width - FiraSpacing.xl).clamp(280.0, 860.0);
    final maxH = (screenSize.height * 0.86).clamp(340.0, 720.0);

    return Focus(
      focusNode: _recorderFocusNode,
      onKeyEvent: _handleRecorderKey,
      child: Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          key: const Key('player_shortcuts_sheet'),
          constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
          child: FiraGlassSurface(
            tier: FiraGlassTier.panel,
            enableDesktopBlur: true,
            showSpecularRim: true,
            showShadow: true,
            tintColor: isDark
                ? FiraPalette.darkSurfaceElevated
                : colors.surfaceElevated,
            opacity: isDark ? 0.88 : 0.95,
            borderRadius: BorderRadius.circular(FiraRadius.xl),
            padding: EdgeInsets.all(
              screenSize.width < 520 ? FiraSpacing.md : FiraSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ShortcutsHeader(
                  copy: copy,
                  hasCustom: bindings.hasCustomBindings,
                  onResetAll: () => _commitBindings(bindings.resetAll()),
                  onClose: widget.onClose,
                ),
                if (_pendingConflictSpec != null &&
                    _pendingConflictOwner != null &&
                    _recordingAction != null) ...[
                  const SizedBox(height: FiraSpacing.sm),
                  _ConflictWarningBanner(
                    copy: copy,
                    locale: locale,
                    keySpec: _pendingConflictSpec!,
                    conflictOwner: _pendingConflictOwner!,
                    onReplace: _confirmReplaceConflict,
                    onCancel: _cancelRecording,
                  ),
                ],
                const SizedBox(height: FiraSpacing.md),
                Flexible(
                  child: LayoutBuilder(
                    builder: (ctx, constraints) {
                      final twoColumn = constraints.maxWidth >= 620;
                      Widget buildCard(PlayerShortcutGroup g) =>
                          _ShortcutGroupCard(
                            group: g,
                            locale: locale,
                            copy: copy,
                            bindings: bindings,
                            recordingAction: _recordingAction,
                            onStartRecording: _startRecording,
                            onCancelRecording: _cancelRecording,
                            onClearAction: (a) =>
                                _commitBindings(bindings.clearBinding(a)),
                            onResetAction: (a) =>
                                _commitBindings(bindings.resetAction(a)),
                          );

                      if (!twoColumn) {
                        return SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < widget.groups.length; i++) ...[
                                if (i > 0)
                                  const SizedBox(height: FiraSpacing.sm),
                                buildCard(widget.groups[i]),
                              ],
                            ],
                          ),
                        );
                      }
                      final leftGroups = <PlayerShortcutGroup>[];
                      final rightGroups = <PlayerShortcutGroup>[];
                      for (var i = 0; i < widget.groups.length; i++) {
                        if (i.isEven) {
                          leftGroups.add(widget.groups[i]);
                        } else {
                          rightGroups.add(widget.groups[i]);
                        }
                      }
                      return SingleChildScrollView(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (var i = 0; i < leftGroups.length; i++) ...[
                                    if (i > 0)
                                      const SizedBox(height: FiraSpacing.sm),
                                    buildCard(leftGroups[i]),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: FiraSpacing.md),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (
                                    var i = 0;
                                    i < rightGroups.length;
                                    i++
                                  ) ...[
                                    if (i > 0)
                                      const SizedBox(height: FiraSpacing.sm),
                                    buildCard(rightGroups[i]),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                _ShortcutsFooterHint(copy: copy),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShortcutsHeader extends StatelessWidget {
  const _ShortcutsHeader({
    required this.copy,
    required this.hasCustom,
    required this.onResetAll,
    this.onClose,
  });

  final _ShortcutsUiCopy copy;
  final bool hasCustom;
  final VoidCallback onResetAll;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: colors.cinemaCyan.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(FiraRadius.control),
            border: Border.all(
              color: colors.cinemaCyan.withValues(alpha: 0.30),
              width: 0.75,
            ),
          ),
          child: Icon(
            Icons.keyboard_rounded,
            size: 18,
            color: colors.cinemaCyan,
          ),
        ),
        const SizedBox(width: FiraSpacing.sm + 2),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                copy.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                copy.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: FiraSpacing.xs),
        TextButton.icon(
          key: const Key('shortcuts_reset_all_btn'),
          onPressed: hasCustom ? onResetAll : null,
          icon: const Icon(Icons.restart_alt_rounded, size: 16),
          label: Text(copy.resetAll),
        ),
        if (onClose != null) ...[
          const SizedBox(width: FiraSpacing.xs),
          IconButton(
            key: const Key('shortcuts_sheet_close_btn'),
            visualDensity: VisualDensity.compact,
            tooltip: copy.closeTooltip,
            onPressed: onClose,
            icon: Icon(Icons.close_rounded, color: colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _ConflictWarningBanner extends StatelessWidget {
  const _ConflictWarningBanner({
    required this.copy,
    required this.locale,
    required this.keySpec,
    required this.conflictOwner,
    required this.onReplace,
    required this.onCancel,
  });

  final _ShortcutsUiCopy copy;
  final Locale locale;
  final String keySpec;
  final PlayerHotkeyAction conflictOwner;
  final VoidCallback onReplace;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Container(
      key: const Key('shortcuts_conflict_banner'),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: colors.danger.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 18, color: colors.danger),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              '${formatKeySpecDisplay(keySpec)} · ${copy.conflictPrefix} "${conflictOwner.localizedLabel(locale)}"',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          TextButton(
            key: const Key('shortcuts_conflict_cancel_btn'),
            onPressed: onCancel,
            child: Text(copy.cancel),
          ),
          FilledButton(
            key: const Key('shortcuts_conflict_replace_btn'),
            onPressed: onReplace,
            child: Text(copy.replaceConflict),
          ),
        ],
      ),
    );
  }
}

class _ShortcutGroupCard extends StatelessWidget {
  const _ShortcutGroupCard({
    required this.group,
    required this.locale,
    required this.copy,
    required this.bindings,
    required this.recordingAction,
    required this.onStartRecording,
    required this.onCancelRecording,
    required this.onClearAction,
    required this.onResetAction,
  });

  final PlayerShortcutGroup group;
  final Locale locale;
  final _ShortcutsUiCopy copy;
  final PlayerHotkeyBindings bindings;
  final PlayerHotkeyAction? recordingAction;
  final ValueChanged<PlayerHotkeyAction> onStartRecording;
  final VoidCallback onCancelRecording;
  final ValueChanged<PlayerHotkeyAction> onClearAction;
  final ValueChanged<PlayerHotkeyAction> onResetAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(FiraSpacing.md),
      decoration: BoxDecoration(
        color: (isDark ? FiraPalette.darkSurface : colors.surfaceVariant)
            .withValues(alpha: isDark ? 0.56 : 0.72),
        borderRadius: BorderRadius.circular(FiraRadius.card),
        border: Border.all(
          color: colors.hairlineBorder.withValues(alpha: isDark ? 0.85 : 0.9),
          width: 0.75,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(group.icon, size: 15, color: group.accentColor),
              const SizedBox(width: FiraSpacing.xs + 2),
              Expanded(
                child: Text(
                  group.localizedTitle(locale),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: onSurface,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          for (var i = 0; i < group.entries.length; i++) ...[
            if (i > 0)
              Divider(
                height: FiraSpacing.sm + 2,
                thickness: 0.6,
                color: colors.hairlineBorder.withValues(alpha: 0.55),
              ),
            _ShortcutRow(
              entry: group.entries[i],
              locale: locale,
              copy: copy,
              bindings: bindings,
              isRecording:
                  group.entries[i].action != null &&
                  group.entries[i].action == recordingAction,
              onStartRecording: onStartRecording,
              onCancelRecording: onCancelRecording,
              onClearAction: onClearAction,
              onResetAction: onResetAction,
            ),
          ],
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.entry,
    required this.locale,
    required this.copy,
    required this.bindings,
    required this.isRecording,
    required this.onStartRecording,
    required this.onCancelRecording,
    required this.onClearAction,
    required this.onResetAction,
  });

  final PlayerShortcutEntry entry;
  final Locale locale;
  final _ShortcutsUiCopy copy;
  final PlayerHotkeyBindings bindings;
  final bool isRecording;
  final ValueChanged<PlayerHotkeyAction> onStartRecording;
  final VoidCallback onCancelRecording;
  final ValueChanged<PlayerHotkeyAction> onClearAction;
  final ValueChanged<PlayerHotkeyAction> onResetAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final action = entry.action;

    if (action == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                entry.localizedLabel(locale),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  height: 1.25,
                ),
              ),
            ),
            const SizedBox(width: FiraSpacing.sm),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              alignment: WrapAlignment.end,
              children: [
                for (final k in entry.keys) _KeycapBadge(label: k),
              ],
            ),
          ],
        ),
      );
    }

    final keySpec = bindings.keySpecFor(action);
    final isCustomized = bindings.isCustomized(action);
    final isUnbound = keySpec.isEmpty;

    return Material(
      color: isRecording
          ? colors.accent.withValues(alpha: 0.16)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(FiraRadius.tag),
      child: InkWell(
        key: Key('shortcut_row_${action.id}'),
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        onTap: () =>
            isRecording ? onCancelRecording() : onStartRecording(action),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  entry.localizedLabel(locale),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isRecording
                        ? colors.accent
                        : colors.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: isRecording ? FontWeight.w700 : FontWeight.w500,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.xs),
              if (isRecording)
                Flexible(
                  flex: 0,
                  child: _KeycapBadge(
                    key: Key('shortcut_recording_${action.id}'),
                    label: copy.pressKeyPrompt,
                    highlighted: true,
                  ),
                )
              else
                Flexible(
                  flex: 0,
                  child: _KeycapBadge(
                    key: Key('shortcut_keycap_${action.id}'),
                    label: isUnbound
                        ? copy.unboundLabel
                        : formatKeySpecDisplay(keySpec),
                    highlighted: isCustomized,
                    muted: isUnbound,
                  ),
                ),
              if (isRecording || (!isUnbound && isCustomized)) ...[
                const SizedBox(width: 2),
                Tooltip(
                  message: copy.clearSingleTooltip,
                  child: InkWell(
                    key: Key('shortcut_clear_${action.id}'),
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    onTap: () => onClearAction(action),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.backspace_outlined,
                        size: 13.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
              if (isCustomized) ...[
                const SizedBox(width: 2),
                Tooltip(
                  message: copy.resetSingleTooltip,
                  child: InkWell(
                    key: Key('shortcut_reset_${action.id}'),
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    onTap: () => onResetAction(action),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.undo_rounded,
                        size: 14,
                        color: colors.accent,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _KeycapBadge extends StatelessWidget {
  const _KeycapBadge({
    super.key,
    required this.label,
    this.highlighted = false,
    this.muted = false,
  });

  final String label;
  final bool highlighted;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      constraints: const BoxConstraints(minWidth: 24),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: highlighted
            ? colors.accent.withValues(alpha: 0.20)
            : (isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : colors.surfaceElevated),
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(
          color: highlighted
              ? colors.accent.withValues(alpha: 0.65)
              : (isDark
                    ? Colors.white.withValues(alpha: 0.22)
                    : colors.outline.withValues(alpha: 0.45)),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: highlighted
              ? colors.accent
              : (muted ? colors.onSurfaceVariant : onSurface),
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _ShortcutsFooterHint extends StatelessWidget {
  const _ShortcutsFooterHint({required this.copy});

  final _ShortcutsUiCopy copy;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Row(
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 13.5,
          color: colors.onSurfaceVariant,
        ),
        const SizedBox(width: FiraSpacing.xs + 2),
        Expanded(
          child: Text(
            copy.footerTip,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ),
      ],
    );
  }
}
