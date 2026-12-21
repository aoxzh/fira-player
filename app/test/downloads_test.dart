import 'package:fira_player/src/bridge/fira_core_service.dart';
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
}