import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _OfflineFakeCore extends FiraCoreService {
  final List<String> calls = [];
  List<FiraOfflineDownload> items = const [
    FiraOfflineDownload(
      itemId: 5,
      itemUid: 'tmdb:movie:5',
      title: 'Interstellar',
      container: 'mkv',
      localPath: '/offline/item_5.mkv',
      status: 'completed',
      bytesDone: 2 * 1024 * 1024 * 1024,
      bytesTotal: 2 * 1024 * 1024 * 1024,
      updatedAt: 1000,
    ),
  ];

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => items;

  @override
  Future<FiraOfflineStorage> offlineStorage() async => FiraOfflineStorage(
    usedBytes: items.fold(0, (a, b) => a + b.bytesDone),
    quotaMb: 20480,
    completedCount: items.length,
    activeCount: 0,
  );

  @override
  Future<void> offlineRemove(int itemId) async {
    calls.add('remove:$itemId');
    items = const [];
  }
}

void main() {
  testWidgets('downloads page renders cached items and removes cache', (
    tester,
  ) async {
    final fake = _OfflineFakeCore();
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
          home: const DownloadsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Offline Downloads'), findsOneWidget);
    expect(find.text('Interstellar'), findsOneWidget);
    expect(find.text('Cached'), findsOneWidget);

    await tester.tap(find.text('Delete cache'));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('remove:5'));
    expect(find.text('No offline downloads yet'), findsOneWidget);
  });

  testWidgets('downloads page displays reserved bytes alongside used bytes', (
    tester,
  ) async {
    final fake = _ReservedStorageFakeCore();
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
          home: const DownloadsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final usedText = tester.widget<Text>(
      find.byKey(const Key('downloads_storage_used_text')),
    );
    expect(usedText.data, contains('Reserved'));
    expect(usedText.data, contains('6.0 MB'));
  });

  testWidgets('downloads page prompts Re-download on source_changed error', (
    tester,
  ) async {
    final fake = _SourceChangedFakeCore();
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
          home: const DownloadsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('download_source_changed_notice_12')), findsOneWidget);
    expect(find.text('Re-download'), findsOneWidget);

    await tester.tap(find.byKey(const Key('download_redownload_12')));
    await tester.pumpAndSettle();
    expect(fake.resumedIds, contains(12));
  });
}

class _SourceChangedFakeCore extends FiraCoreService
    with FiraLibraryBridgeHooks {
  final List<int> resumedIds = [];

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => const [
    FiraOfflineDownload(
      itemId: 12,
      itemUid: 'tmdb:movie:12',
      title: 'Arrival',
      container: 'mp4',
      localPath: '/offline/item_12.mp4',
      status: 'failed',
      bytesDone: 0,
      bytesTotal: 16384,
      error:
          'source_changed: source file changed since download started; please re-download',
      updatedAt: 3000,
    ),
  ];

  @override
  Future<FiraOfflineStorage> offlineStorage() async => const FiraOfflineStorage(
    usedBytes: 0,
    reservedBytes: 0,
    quotaMb: 20480,
    completedCount: 0,
    activeCount: 0,
  );

  @override
  Future<FiraOfflineDownload>? onOfflineResume(int itemId) async {
    resumedIds.add(itemId);
    return FiraOfflineDownload(
      itemId: itemId,
      itemUid: 'tmdb:movie:$itemId',
      title: 'Arrival',
      container: 'mp4',
      localPath: '/offline/item_$itemId.mp4',
      status: 'queued',
      bytesDone: 0,
      bytesTotal: 16384,
      updatedAt: 3001,
    );
  }
}

class _ReservedStorageFakeCore extends FiraCoreService {
  @override
  Future<List<FiraOfflineDownload>> offlineList() async => const [
    FiraOfflineDownload(
      itemId: 9,
      itemUid: 'tmdb:movie:9',
      title: 'Dune',
      container: 'mkv',
      localPath: '/offline/item_9.mkv',
      status: 'queued',
      bytesDone: 0,
      bytesTotal: 6 * 1024 * 1024,
      updatedAt: 2000,
    ),
  ];

  @override
  Future<FiraOfflineStorage> offlineStorage() async => const FiraOfflineStorage(
    usedBytes: 2 * 1024 * 1024,
    reservedBytes: 6 * 1024 * 1024,
    quotaMb: 8,
    completedCount: 1,
    activeCount: 1,
  );
}