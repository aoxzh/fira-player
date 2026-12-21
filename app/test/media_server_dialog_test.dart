import 'package:fira_player/src/features/sources/plex_pin_dialog.dart';
import 'package:fira_player/src/features/sources/server_source_dialog.dart';
import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/external_url.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness(Widget Function(BuildContext) launcher) {
  return ProviderScope(
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => launcher(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('isMediaServerKind recognizes only Jellyfin / Emby / Plex', () {
    expect(isMediaServerKind('jellyfin'), isTrue);
    expect(isMediaServerKind('emby'), isTrue);
    expect(isMediaServerKind('plex'), isTrue);
    expect(isMediaServerKind('smb'), isFalse);
    expect(isMediaServerKind('local'), isFalse);
  });

  test('openExternalUrl rejects non-http schemes', () async {
    expect(await openExternalUrl('file:///C:/Windows/System32/calc.exe'), isFalse);
    expect(await openExternalUrl('javascript:alert(1)'), isFalse);
    expect(await openExternalUrl(''), isFalse);
  });

  testWidgets('server dialog validates address and switches to Plex PIN mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness((context) {
        showServerSourceDialog(context);
        return const SizedBox.shrink();
      }),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Add Media Server'), findsOneWidget);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);

    // 空地址保存应提示先填写服务器地址（而非静默失败）
    await tester.tap(find.text('Add & Scan'));
    await tester.pump();
    expect(find.text('Enter the server URL first'), findsOneWidget);

    // 切换为 Plex 后应展示 PIN 授权按钮与可选 X-Plex-Token 输入框
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plex').last);
    await tester.pumpAndSettle();
    expect(find.text('Sign in with Plex PIN'), findsOneWidget);
    expect(find.text('X-Plex-Token (optional)'), findsOneWidget);
    expect(find.text('Username'), findsNothing);
  });

  testWidgets('Plex PIN dialog surfaces bridge errors in fallback mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness((context) {
        showPlexPinDialog(context);
        return const SizedBox.shrink();
      }),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Sign in with Plex PIN'), findsWidgets);
    expect(find.textContaining('Native Fira core is unavailable'), findsOneWidget);
    expect(find.text('Regenerate'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });
}
