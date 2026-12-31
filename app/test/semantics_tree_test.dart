// Regression guard for desktop accessibility (`ui::AXTree`) semantics tree
// validity (flutter#190357) and `FiraSlider` adoption across `app/lib/src/`.
//
// Mirrors the engine's AccessibilityBridge checks:
// 1. Every serialized semantics node is either the root (id 0) or reachable
//    from root via `childrenInTraversalOrder` (no orphan OverlayPortal nodes).
// 2. Any node that moves to a new parent is itself present in the update
//    (no "Nodes left pending by the update").

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _MirrorTree {
  final Map<int, List<int>> children = <int, List<int>>{};
  final List<String> errors = <String>[];

  void reset() {
    children.clear();
    errors.clear();
  }

  void apply(Map<int, List<int>> update) {
    final parentOf = <int, int>{
      for (final e in children.entries)
        for (final c in e.value) c: e.key,
    };
    for (final e in update.entries) {
      for (final c in e.value) {
        final oldParent = parentOf[c];
        if (oldParent != null && oldParent != e.key && !update.containsKey(c)) {
          errors.add(
            '$c moved from $oldParent to ${e.key} without an update of its '
            'own (Nodes left pending by the update)',
          );
        }
      }
    }
    children.addAll(update);
    final reachable = <int>{};
    void walk(int id) {
      if (!reachable.add(id)) return;
      for (final c in children[id] ?? const <int>[]) {
        walk(c);
      }
    }

    walk(0);
    for (final id in update.keys) {
      if (!reachable.contains(id)) {
        errors.add('$id will not be in the tree and is not the new root');
      }
    }
    children.removeWhere((id, _) => !reachable.contains(id));
  }
}

class _RecordingBuilder implements ui.SemanticsUpdateBuilder {
  _RecordingBuilder(this._real, this._tree);

  final ui.SemanticsUpdateBuilder _real;
  final _MirrorTree _tree;
  final Map<int, List<int>> _nodes = <int, List<int>>{};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final args = invocation.namedArguments;
    if (invocation.memberName == #updateNode) {
      final id = args[#id] as int;
      final kids = args[#childrenInTraversalOrder] as Int32List;
      _nodes[id] = kids.toList();
      return Function.apply(_real.updateNode, const [], args);
    }
    if (invocation.memberName == #updateCustomAction) {
      return Function.apply(_real.updateCustomAction, const [], args);
    }
    if (invocation.memberName == #build) {
      _tree.apply(_nodes);
      return _real.build();
    }
    return super.noSuchMethod(invocation);
  }
}

class _RecordingBinding extends AutomatedTestWidgetsFlutterBinding {
  final _MirrorTree tree = _MirrorTree();

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() =>
      _RecordingBuilder(super.createSemanticsUpdateBuilder(), tree);
}

void main() {
  final binding = _RecordingBinding();
  setUp(binding.tree.reset);

  testWidgets(
    'FiraSlider exposes a single accessible slider node and adjusts via semantics actions',
    (tester) async {
      final semantics = tester.ensureSemantics();
      var value = 0.5;
      final events = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Padding(
                padding: const EdgeInsets.all(24),
                child: FiraSlider(
                  key: const Key('test_fira_slider'),
                  value: value,
                  label: '${(value * 100).round()}%',
                  semanticLabel: 'Volume',
                  semanticFormatterCallback: (v) => '${(v * 100).round()}%',
                  flush: true,
                  dense: true,
                  onChangeStart: (_) => events.add('start'),
                  onChanged: (v) => setState(() => value = v),
                  onChangeEnd: (_) => events.add('end'),
                ),
              ),
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.byType(FiraSlider)),
        isSemantics(
          isSlider: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          label: 'Volume',
          value: '50%',
          increasedValue: '55%',
          decreasedValue: '45%',
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
      // Material's internal slider & OverlayPortal value-indicator nodes are excluded.
      expect(find.semantics.byFlag(ui.SemanticsFlag.isSlider), findsOneWidget);

      tester.semantics.increase(find.semantics.byLabel('Volume'));
      await tester.pump();
      expect(value, closeTo(0.55, 1e-9));
      expect(events, ['start', 'end']);

      tester.semantics.decrease(find.semantics.byLabel('Volume'));
      await tester.pump();
      expect(value, closeTo(0.50, 1e-9));

      semantics.dispose();
      expect(tester.takeException(), isNull);
      expect(binding.tree.errors, isEmpty);
    },
  );

  testWidgets(
    'dynamic enable/disable and tooltip hover around FiraSlider inside desktop shell keep AXTree valid',
    (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var enabled = false;
      var seek = 0.0;
      late StateSetter rebuildBar;

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: IndexedStack(
              sizing: StackFit.expand,
              children: [
                for (var i = 0; i < 3; i++)
                  Navigator(
                    onGenerateRoute: (settings) => MaterialPageRoute<void>(
                      settings: settings,
                      builder: (_) => Center(child: Text('Tab $i')),
                    ),
                  ),
              ],
            ),
            bottomNavigationBar: StatefulBuilder(
              builder: (context, setState) {
                rebuildBar = setState;
                return SizedBox(
                  height: 64,
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Play',
                        onPressed: () {},
                        icon: const Icon(Icons.play_arrow_rounded),
                      ),
                      Expanded(
                        child: FiraSlider(
                          value: seek,
                          max: 100,
                          divisions: 20,
                          label: '${seek.round()}s',
                          semanticLabel: 'Seek',
                          dense: true,
                          flush: true,
                          onChanged: enabled
                              ? (v) => setState(() => seek = v)
                              : null,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Trigger a hover tooltip on the bar, then dynamically enable & scrub the slider.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byTooltip('Play')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Play'), findsWidgets);

      rebuildBar(() {
        enabled = true;
        seek = 35;
      });
      await tester.pump(const Duration(milliseconds: 400));

      rebuildBar(() {
        seek = 70;
      });
      await tester.pump(const Duration(milliseconds: 400));

      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(seconds: 1));

      semantics.dispose();
      expect(tester.takeException(), isNull);
      expect(binding.tree.errors, isEmpty);
    },
  );

  test(
    'no Dart file under lib/src/ uses raw Slider( directly (100% FiraSlider coverage)',
    () {
      final srcDir = Directory('lib/src');
      expect(
        srcDir.existsSync(),
        isTrue,
        reason: 'Run flutter test from the app/ directory.',
      );

      // Only FiraSlider itself may wrap Material Slider(.
      const allowedFiles = <String>{
        'lib/src/widgets/fira_slider.dart',
      };

      final rawSliderPattern = RegExp(r'\bSlider\(');
      final offenders = <String>[];

      for (final entity in srcDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normalized = entity.path.replaceAll('\\', '/');
        if (allowedFiles.contains(normalized)) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.trimLeft().startsWith('//')) continue;
          if (rawSliderPattern.hasMatch(line)) {
            offenders.add('$normalized:${i + 1}: ${line.trim()}');
          }
        }
      }

      expect(
        offenders,
        isEmpty,
        reason:
            'Use FiraSlider instead of raw Material Slider to prevent Windows '
            'AXTree crashes (flutter#190357):\n${offenders.join('\n')}',
      );
    },
  );
}
