import 'package:fira_player/src/features/settings/app_update_dialog.dart';
import 'package:fira_player/src/features/settings/app_updater.dart';
import 'package:fira_player/src/features/settings/release_notes_markdown.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'ReleaseNotesMarkdown renders headings, lists, inline styles, links, dividers, and tables',
    (tester) async {
      final opened = <String>[];
      const sample = '''
Fira Player **0.6.0** release. Report issues on [GitHub Issues](https://github.com/aoxzh/fira-player/issues).

## Highlights

### Offline Downloads & Plugins

- Shared Web Video Sniffer with `m3u8` / `mp4` support
  - **Optional** `yt-download` plugin
1. First ordered step
2. *Second* ordered step

---

| Platform | Package |
| --- | --- |
| Windows | `fira-player-0.6.0-windows-x64.zip` |
| Android | `fira-player-0.6.0-android-arm64.apk` |
''';

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReleaseNotesMarkdown(
                data: sample,
                onOpenLink: (url) async => opened.add(url),
              ),
            ),
          ),
        ),
      );

      expect(find.textContaining('Highlights'), findsOneWidget);
      expect(find.textContaining('Offline Downloads & Plugins'), findsOneWidget);
      expect(find.textContaining('m3u8'), findsOneWidget);
      expect(find.textContaining('First ordered step'), findsOneWidget);
      expect(find.textContaining('Second'), findsOneWidget);
      expect(
        find.textContaining('fira-player-0.6.0-windows-x64.zip'),
        findsOneWidget,
      );
      expect(find.byType(Divider), findsOneWidget);
      expect(find.byType(Table), findsOneWidget);
      // Raw Markdown heading markers should be stripped.
      expect(find.text('## Highlights'), findsNothing);
      expect(find.text('### Offline Downloads & Plugins'), findsNothing);
    },
  );

  testWidgets(
    'AppUpdateDialog renders release notes via ReleaseNotesMarkdown and falls back when empty',
    (tester) async {
      const infoWithMarkdown = AppUpdateInfo(
        version: 'v0.6.0',
        releaseUrl: 'https://github.com/aoxzh/fira-player/releases/tag/v0.6.0',
        notes: '## New Features\n- **Cinema** Markdown notes\n- `SHA-256` verified',
        isPrerelease: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: firaLightTheme(),
          home: Scaffold(
            body: AppUpdateDialog(
              info: infoWithMarkdown,
              isAndroidOverride: false,
              operatingSystemOverride: 'ios',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ReleaseNotesMarkdown), findsOneWidget);
      expect(find.textContaining('New Features'), findsOneWidget);
      expect(find.text('## New Features'), findsNothing);
      expect(find.textContaining('Cinema'), findsOneWidget);

      // Empty release notes should show fallback text without ReleaseNotesMarkdown.
      const infoEmpty = AppUpdateInfo(
        version: 'v0.6.1',
        releaseUrl: 'https://github.com/aoxzh/fira-player/releases/tag/v0.6.1',
        notes: '',
        isPrerelease: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: firaDarkTheme(),
          home: Scaffold(
            body: AppUpdateDialog(
              info: infoEmpty,
              isAndroidOverride: false,
              operatingSystemOverride: 'ios',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ReleaseNotesMarkdown), findsNothing);
    },
  );
}
