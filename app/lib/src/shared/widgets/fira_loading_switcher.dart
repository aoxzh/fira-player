// Delayed no-flash skeleton switcher (ported from lekis-music).
//
// * Fast loads finishing within [delay] (default 150 ms) never flash a skeleton
//   and display [child] directly with zero fade delay.
// * Slower loads reveal [skeleton] after [delay] and cross-fade smoothly to
//   [child] once ready.
// * Content-to-content updates (provider refreshes) keep previous content visible
//   during [delay] and never flash.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../locale_text.dart';

/// Default delay before revealing a loading skeleton so fast SQLite/local
/// loads complete without flickering placeholders.
const Duration kFiraSkeletonDelay = Duration(milliseconds: 150);

/// Cross-fade duration when transitioning between skeleton and loaded content.
const Duration kFiraContentFade = Duration(milliseconds: 200);

enum _LoadPhase { pending, skeleton, content }

/// Switches from [skeleton] to [child] once [loading] becomes `false`, hiding
/// the skeleton for [delay] so quick loads never flicker.
class FiraLoadingSwitcher extends StatefulWidget {
  const FiraLoadingSwitcher({
    super.key,
    required this.loading,
    required this.skeleton,
    required this.child,
    this.delay = kFiraSkeletonDelay,
    this.fadeDuration = kFiraContentFade,
    this.loadingSemanticsLabel,
  });

  final bool loading;
  final Widget skeleton;
  final Widget child;
  final Duration delay;
  final Duration fadeDuration;
  final String? loadingSemanticsLabel;

  @override
  State<FiraLoadingSwitcher> createState() => _FiraLoadingSwitcherState();
}

class _FiraLoadingSwitcherState extends State<FiraLoadingSwitcher> {
  static const _contentKey = ValueKey('fira-loading-content');
  static const _skeletonKey = ValueKey('fira-loading-skeleton');
  static const _pendingKey = ValueKey('fira-loading-pending');

  late _LoadPhase _phase;
  Timer? _timer;
  late Duration _fade;
  Widget? _lastContent;

  @override
  void initState() {
    super.initState();
    if (widget.loading) {
      _phase = _LoadPhase.pending;
      _fade = Duration.zero;
      _arm();
    } else {
      _phase = _LoadPhase.content;
      _fade = widget.fadeDuration;
    }
  }

  @override
  void didUpdateWidget(covariant FiraLoadingSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading) {
      if (_phase == _LoadPhase.content) {
        _phase = _LoadPhase.pending;
        _arm();
      }
    } else if (_phase != _LoadPhase.content) {
      _timer?.cancel();
      _timer = null;
      _fade = _phase == _LoadPhase.skeleton
          ? widget.fadeDuration
          : Duration.zero;
      _phase = _LoadPhase.content;
    }
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(widget.delay, () {
      if (!mounted) return;
      setState(() {
        _phase = _LoadPhase.skeleton;
        _fade = widget.fadeDuration;
        _lastContent = null;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    final Widget current;
    switch (_phase) {
      case _LoadPhase.content:
        _lastContent = widget.child;
        current = KeyedSubtree(key: _contentKey, child: widget.child);
      case _LoadPhase.pending:
        final last = _lastContent;
        current = last == null
            ? const SizedBox.shrink(key: _pendingKey)
            : KeyedSubtree(key: _contentKey, child: last);
      case _LoadPhase.skeleton:
        final label =
            widget.loadingSemanticsLabel ??
            FiraLocaleText.of(
              context,
              en: 'Loading',
              zhHans: '加载中',
              zhHant: '載入中',
              ja: '読み込み中',
            );
        current = KeyedSubtree(
          key: _skeletonKey,
          child: Semantics(
            label: label,
            child: ExcludeSemantics(
              child: IgnorePointer(child: widget.skeleton),
            ),
          ),
        );
    }

    return AnimatedSwitcher(
      duration: reduceMotion ? Duration.zero : _fade,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: _layout,
      child: current,
    );
  }

  static Widget _layout(Widget? current, List<Widget> previous) => Stack(
    fit: StackFit.passthrough,
    alignment: AlignmentDirectional.topStart,
    children: [...previous, ?current],
  );
}

/// Skeleton widget that remains invisible until [delay] elapses, for loading
/// branches that cannot wrap their sibling content in [FiraLoadingSwitcher].
class FiraDelayedSkeleton extends StatelessWidget {
  const FiraDelayedSkeleton({
    super.key,
    required this.child,
    this.delay = kFiraSkeletonDelay,
  });

  final Widget child;
  final Duration delay;

  @override
  Widget build(BuildContext context) => FiraLoadingSwitcher(
    loading: true,
    delay: delay,
    skeleton: child,
    child: const SizedBox.shrink(),
  );
}

/// Convenience [AsyncValue] helper combining `when` with [FiraLoadingSwitcher].
extension FiraAsyncSkeleton<T> on AsyncValue<T> {
  Widget whenSkeleton({
    required Widget skeleton,
    required Widget Function(T data) data,
    required Widget Function(Object error, StackTrace stackTrace) error,
    Duration delay = kFiraSkeletonDelay,
    bool waitFor = false,
  }) {
    final content = when<Widget?>(
      data: (value) => waitFor ? null : data(value),
      error: error,
      loading: () => null,
    );
    return FiraLoadingSwitcher(
      loading: content == null,
      delay: delay,
      skeleton: skeleton,
      child: content ?? const SizedBox.shrink(),
    );
  }
}
