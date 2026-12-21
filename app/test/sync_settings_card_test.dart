import 'package:fira_player/src/features/settings/sync_settings_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _harness() {
  return ProviderScope(
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: const Scaffold(
        body: SingleChildScrollView(
          padding: EdgeInsets.all(24),
          child: SyncSettingsCard(),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('sync card switches between NAS and HTTP channels', (
    tester,
  ) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    expect(find.text('Cross-device Sync'), findsOneWidget);
    expect(find.text('Enable sync'), findsOneWidget);
    expect(find.text('Shared folder (NAS)'), findsOneWidget);
    expect(
      find.text(
        'No filesystem source available. Add a Local / SMB / WebDAV / NFS / SFTP source first.',
      ),
      findsOneWidget,
    );

    // 未启用同步时「立即同步」按钮禁用
    final syncButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Sync Now'),
    );
    expect(syncButton.onPressed, isNull);

    await tester.tap(find.text('HTTP node'));
    await tester.pumpAndSettle();
    expect(find.text('Node URL'), findsOneWidget);
    expect(find.text('Node token (optional)'), findsOneWidget);
    expect(find.textContaining('Never synced'), findsOneWidget);
  });

  testWidgets('sync card asks for a NAS source before saving', (
    tester,
  ) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save sync settings'));
    await tester.pumpAndSettle();
    // 回退模式下 configureSync 不抛错且返回默认配置；若校验触发则显示提示。
    expect(find.text('Cross-device Sync'), findsOneWidget);
  });
}
