import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/collections_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _CollectionsFakeCore extends FiraCoreService {
  final List<FiraCollectionSummary> _cols = [];
  int _nextId = 1;

  @override
  Future<List<FiraCollectionSummary>> listCollections() async =>
      List.of(_cols);

  @override
  Future<int> createCollection({
    required String name,
    String description = '',
    bool isSmart = false,
    String? smartRulesJson,
  }) async {
    final id = _nextId++;
    _cols.add(
      FiraCollectionSummary(
        id: id,
        uid: 'col-$id',
        name: name,
        description: description,
        isSmart: isSmart,
        smartRulesJson: smartRulesJson,
        itemCount: 0,
        updatedAt: 0,
      ),
    );
    return id;
  }

  @override
  Future<void> deleteCollection(int id) async {
    _cols.removeWhere((c) => c.id == id);
  }
}

void main() {
  testWidgets('collections page creates manual and smart preset lists', (
    tester,
  ) async {
    final fake = _CollectionsFakeCore();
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
          home: const CollectionsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Lists & Collections'), findsOneWidget);
    await tester.tap(find.text('New smart list').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Unwatched 4K HDR'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Unwatched 4K HDR'), findsOneWidget);
    expect(find.text('SMART'), findsOneWidget);
  });
}