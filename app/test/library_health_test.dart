import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/library_health_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _HealthFakeCore extends FiraCoreService {
  final List<String> calls = [];
  List<FiraDuplicateVideoGroup> dups = const [
    FiraDuplicateVideoGroup(
      key: 'movie:tmdb:438631',
      title: 'Dune',
      year: 2021,
      keepFileId: 101,
      entries: [
        FiraDuplicateVideoEntry(
          itemId: 1,
          fileId: 101,
          sourceId: 1,
          sourceName: 'NAS',
          title: 'Dune',
          path: 'Movies/Dune.2160p.HDR10.mkv',
          container: 'mkv',
          resolutionBadge: '4K',
          hdrBadge: 'HDR10',
          videoCodec: 'hevc',
          sizeBytes: 24 * 1024 * 1024 * 1024,
          durationMs: 9300000,
          qualityScore: 400,
          suggestedKeep: true,
        ),
        FiraDuplicateVideoEntry(
          itemId: 1,
          fileId: 102,
          sourceId: 1,
          sourceName: 'NAS',
          title: 'Dune',
          path: 'Movies/Dune.1080p.mkv',
          container: 'mkv',
          resolutionBadge: '1080p',
          sizeBytes: 4 * 1024 * 1024 * 1024,
          durationMs: 9300000,
          qualityScore: 200,
          suggestedKeep: false,
        ),
      ],
    ),
  ];

  @override
  Future<FiraHealthSummary> healthSummary() async => FiraHealthSummary(
    totalItems: 10,
    duplicateGroupCount: dups.length,
    missingPosterCount: 0,
    unmatchedMetadataCount: 0,
    missingFileCount: 1,
  );

  @override
  Future<List<FiraDuplicateVideoGroup>> healthDuplicates() async => dups;

  @override
  Future<List<FiraHealthIssueItem>> healthIssues(
    String kind, {
    int limit = 200,
  }) async {
    if (kind == 'missing_file') {
      return const [
        FiraHealthIssueItem(
          kind: 'missing_file',
          itemId: 9,
          fileId: 55,
          title: 'Ghost Movie',
          path: 'Movies/Ghost.mkv',
          detail: 'Local file missing on disk',
        ),
      ];
    }
    return const [];
  }

  @override
  Future<bool> healthRemoveFile({
    required int fileId,
    bool deleteFromDisk = false,
  }) async {
    calls.add('remove:$fileId:$deleteFromDisk');
    dups = const [];
    return true;
  }

  @override
  Future<int> healthPruneMissing() async {
    calls.add('prune');
    return 1;
  }
}

void main() {
  testWidgets('library health displays duplicates and removes lower copy', (
    tester,
  ) async {
    final fake = _HealthFakeCore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: firaDarkTheme(),
          home: const LibraryHealthPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Library Health'), findsOneWidget);
    expect(find.text('Dune (2021)'), findsOneWidget);
    expect(find.text('Keep'), findsOneWidget);
    expect(find.text('4K'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);

    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(fake.calls, contains('remove:102:false'));

    await tester.tap(find.text('Missing files (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Ghost Movie'), findsOneWidget);
    await tester.tap(find.text('Clean up missing'));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('prune'));
  });
}