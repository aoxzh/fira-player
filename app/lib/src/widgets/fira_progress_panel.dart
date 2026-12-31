// Idempotent non-dismissible progress modal (ported from lekis-music).
//
// Safe against two common dialog-closing races:
// 1. Work finishing before the dialog route mounts its first frame;
// 2. Another route pushing on top of the progress modal before completion.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';
import 'fira_adaptive_sheet.dart';

/// Opens a hinge-safe non-dismissible [FiraAdaptiveDialog] driven by [progress]
/// and returns an idempotent close callback that safely removes the route and
/// disposes [progress] (unless [disposeProgress] is `false`).
Future<void> Function() showFiraProgressPanel<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required ValueNotifier<T> progress,
  required Widget Function(BuildContext context, T value) builder,
  bool disposeProgress = true,
}) {
  final opened = Completer<ModalRoute<void>>();
  final dismissed = showFiraAdaptiveDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      final route = ModalRoute.of<void>(dialogContext);
      if (route != null && !opened.isCompleted) {
        opened.complete(route);
      }
      return PopScope(
        canPop: false,
        child: FiraAdaptiveDialog(
          titleText: title,
          subtitle: subtitle,
          contentPadding: const EdgeInsets.all(FiraSpacing.lg),
          content: ValueListenableBuilder<T>(
            valueListenable: progress,
            builder: (ctx, value, _) => builder(ctx, value),
          ),
        ),
      );
    },
  );

  Future<void> close() async {
    final route = await Future.any<ModalRoute<void>?>([
      opened.future,
      dismissed.then((_) => null),
    ]);
    if (route != null) {
      if (route.isCurrent) {
        route.navigator?.pop();
      } else if (route.isActive) {
        route.navigator?.removeRoute(route);
      }
    }
    await dismissed;
    if (disposeProgress) {
      progress.dispose();
    }
  }

  Future<void>? closing;
  return () => closing ??= close();
}
