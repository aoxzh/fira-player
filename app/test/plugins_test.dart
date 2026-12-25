import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _PluginsFakeCore extends FiraCoreService {
  final List<String> calls = [];
  List<FiraPluginInfo> items = const [
    FiraPluginInfo(
      id: 'org.fira.demo',
      name: 'Demo Rule',
      version: '1.0.0',
      author: 'Community',
      kinds: ['source'],
      runtime: 'rule',
      enabled: true,
      capabilities: ['search'],
      domains: ['api.example.com'],
      verified: true,
      installedAt: 1000,
    ),
  ];

  @override
  Future<List<FiraPluginInfo>> pluginList() async => items;

  @override
  Future<String> pluginInvoke({
    required String pluginId,
    required String capability,
    required String paramsJson,
  }) async {
    calls.add('invoke:$pluginId:$capability');
    return '{"items":[{"title":"Dune"}]}';
  }

  @override
  Future<FiraPluginInfo> pluginSetEnabled(
    String pluginId,
    bool enabled,
  ) async {
    calls.add('toggle:$pluginId:$enabled');
    items = [
      FiraPluginInfo(
        id: items[0].id,
        name: items[0].name,
        version: items[0].version,
        author: items[0].author,
        kinds: items[0].kinds,
        runtime: items[0].runtime,
        enabled: enabled,
        capabilities: items[0].capabilities,
        domains: items[0].domains,
        verified: items[0].verified,
        installedAt: items[0].installedAt,
      ),
    ];
    return items[0];
  }
}

void main() {
  testWidgets('plugins page lists plugins, invokes test call, and toggles', (
    tester,
  ) async {
    final fake = _PluginsFakeCore();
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
          home: const PluginsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Plugins & Rules'), findsOneWidget);
    expect(find.text('Demo Rule v1.0.0'), findsOneWidget);
    expect(find.text('RULE'), findsOneWidget);
    expect(find.text('Verified'), findsOneWidget);

    await tester.ensureVisible(find.text('Test'));
    await tester.tap(find.text('Test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();

    expect(fake.calls, contains('invoke:org.fira.demo:search'));
    expect(find.textContaining('"title":"Dune"'), findsOneWidget);
  });
}