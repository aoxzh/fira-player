import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Fira Player 前端架构与可维护性守卫（复用自 moonmusic）。
void main() {
  final featuresDir = Directory('lib/src/features');

  test('no feature Dart file exceeds 1000 lines', () {
    expect(
      featuresDir.existsSync(),
      isTrue,
      reason: 'Run flutter test from the app/ directory.',
    );
    const maxLines = 1000;
    final offenders = <String>[];
    for (final entity in featuresDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final lineCount = entity.readAsLinesSync().length;
      if (lineCount > maxLines) {
        offenders.add('${entity.path} ($lineCount lines > $maxLines)');
      }
    }
    expect(offenders, isEmpty);
  });

  test('no duplicate sheet or dialog basenames across features', () {
    final byBasename = <String, List<String>>{};
    for (final entity in featuresDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final basename = entity.path.replaceAll('\\', '/').split('/').last;
      if (basename.endsWith('_sheet.dart') ||
          basename.endsWith('_dialog.dart')) {
        byBasename.putIfAbsent(basename, () => []).add(entity.path);
      }
    }
    final duplicates = byBasename.entries
        .where((e) => e.value.length > 1)
        .map((e) => '${e.key}: ${e.value.join(", ")}')
        .toList();
    expect(duplicates, isEmpty);
  });
}
