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
    if (kind == 'missing_poster') {
      return const [
        FiraHealthIssueItem(
          kind: 'missing_poster',
          itemId: 12,
          title: 'Unmatched Indie',
          year: 2023,
          path: 'Movies/Unmatched.Indie.mkv',
          detail: 'Missing poster artwork',
        ),
      ];
    }
    if (kind == 'optical_disc') {
      return const [
        FiraHealthIssueItem(
          kind: 'optical_disc',
          itemId: 21,
          fileId: 77,
          title: 'Interstellar 4K',
          year: 2014,
          path: 'Movies/Interstellar/BDMV/index.bdmv',
          detail: 'Blu-ray BDMV folder (4K · HDR10)',
        ),
      ];
    }
    return const [];
  }

  @override
  Future<FiraEnrichStats> enrichLibrary({int limit = 200}) async {
    calls.add('enrich_library');
    return const FiraEnrichStats(processed: 1, autoApplied: 1);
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

    // Metadata tab batch scrape action (LIB-10)
    await tester.tap(find.text('Missing posters (0)'));
    await tester.pumpAndSettle();
    expect(find.text('Unmatched Indie (2023)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('health_batch_enrich_btn')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('enrich_library'));

    // Optical / BDMV tab (prd-core optical_disc healthIssues contract)
    final opticalTab = find.byKey(const Key('health_tab_optical_disc'));
    await tester.ensureVisible(opticalTab);
    await tester.tap(opticalTab);
    await tester.pumpAndSettle();
    expect(find.text('Interstellar 4K (2014)'), findsOneWidget);
    expect(find.text('BDMV'), findsOneWidget);
    expect(find.textContaining('Blu-ray BDMV folder'), findsOneWidget);
  });
}