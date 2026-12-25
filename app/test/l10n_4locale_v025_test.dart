import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/settings/about_section_card.dart';
import 'package:fira_player/src/features/settings/bluray_menu_settings_card.dart';
import 'package:fira_player/src/features/settings/media_integrations_card.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/features/settings/sync_settings_card.dart';
import 'package:fira_player/src/features/sources/dlna_browser_dialog.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _L10nFakeCore extends FiraCoreService {
  _L10nFakeCore({
    this.sources = const [],
    this.syncConfig = const FiraSyncConfig(),
  });

  final List<FiraSource> sources;
  final FiraSyncConfig syncConfig;

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<FiraSyncConfig> getSyncConfig() async => syncConfig;
}

Widget _wrapLocale(
  Widget child, {
  required Locale locale,
  FiraCoreService? core,
}) {
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('4-Locale ARB parity & hardcoded ternary guard', () {
    test('all 5 ARB files have 100% matching key sets and zero empty values', () {
      const arbFiles = [
        'lib/l10n/app_en.arb',
        'lib/l10n/app_zh.arb',
        'lib/l10n/app_zh_TW.arb',
        'lib/l10n/app_zh_Hant.arb',
        'lib/l10n/app_ja.arb',
      ];
      final placeholderPattern = RegExp(r'\{([a-zA-Z0-9_]+)\}');
      final parsed = <String, Map<String, String>>{};

      for (final path in arbFiles) {
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: 'Missing ARB file: $path');
        final raw = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        final entries = <String, String>{};
        for (final entry in raw.entries) {
          if (entry.key.startsWith('@')) continue;
          expect(
            entry.value,
            isA<String>(),
            reason: '$path key "${entry.key}" must be a String',
          );
          final value = entry.value as String;
          expect(
            value.trim().isNotEmpty,
            isTrue,
            reason: '$path key "${entry.key}" must not be empty',
          );
          entries[entry.key] = value;
        }
        parsed[path] = entries;
      }

      final base = parsed['lib/l10n/app_en.arb']!;
      final baseKeys = base.keys.toSet();
      expect(baseKeys.length, greaterThan(700));

      for (final entry in parsed.entries) {
        final keys = entry.value.keys.toSet();
        expect(
          keys.difference(baseKeys),
          isEmpty,
          reason: '${entry.key} has extra keys not in app_en.arb',
        );
        expect(
          baseKeys.difference(keys),
          isEmpty,
          reason: '${entry.key} is missing keys from app_en.arb',
        );
        for (final k in baseKeys) {
          final expectedPh = placeholderPattern
              .allMatches(base[k]!)
              .map((m) => m.group(1)!)
              .toSet();
          final actualPh = placeholderPattern
              .allMatches(entry.value[k]!)
              .map((m) => m.group(1)!)
              .toSet();
          expect(
            actualPh,
            expectedPh,
            reason: '${entry.key} key "$k" placeholder mismatch',
          );
        }
      }
    });

    test('settings and sources contain zero hardcoded zh ? ternaries', () {
      final ternaryPattern = RegExp(r'\b(_?isZh|zh)\s*\?');
      final offenders = <String>[];
      for (final dirPath in const [
        'lib/src/features/settings',
        'lib/src/features/sources',
      ]) {
        final dir = Directory(dirPath);
        for (final entity in dir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final text = entity.readAsStringSync();
          final hits = ternaryPattern.allMatches(text).length;
          if (hits > 0) {
            offenders.add('${entity.path}: $hits');
          }
        }
      }
      expect(offenders, isEmpty);
    });
  });

  group('Japanese (ja) rendering across Settings, About, and Sources', () {
    const ja = Locale('ja');

    testWidgets('SettingsPage & subcards render native Japanese strings', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapLocale(const SettingsPage(), locale: ja));
      await tester.pumpAndSettle();

      expect(find.text('外観と TV モード'), findsOneWidget);
      expect(find.text('メタデータ取得（API キー不要）'), findsOneWidget);
      expect(find.text('スキャン後に自動でメタデータを取得'), findsOneWidget);
      expect(find.text('Metadata & Scraping (Zero-Key)'), findsNothing);

      // Verify PlaybackEngineSettingsCard, BlurayMenuSettingsCard, MediaIntegrationsCard directly
      await tester.pumpWidget(
        _wrapLocale(
          const SingleChildScrollView(
            child: Column(
              children: [
                PlaybackEngineSettingsCard(),
                BlurayMenuSettingsCard(),
                MediaIntegrationsCard(),
              ],
            ),
          ),
          locale: ja,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ビデオエンジン · 4K HDR＆ハードウェアデコード'), findsOneWidget);
      expect(find.text('Blu-ray フルディスクメニュー · HDMV & BD-J'), findsOneWidget);
      expect(find.text('字幕・弾幕・AI 翻訳のキーチェーン認証'), findsOneWidget);
      expect(find.text('Video Engine · 4K HDR & Hardware Decode'), findsNothing);
    });

    testWidgets('AboutSectionCard renders Japanese hero, gallery, and licenses', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapLocale(
          const SingleChildScrollView(child: AboutSectionCard()),
          locale: ja,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fira Player · 炎獅シネマ'), findsOneWidget);
      expect(find.text('ソフトウェアアップデート'), findsOneWidget);
      expect(find.text('診断とログ'), findsOneWidget);
      expect(find.text('ブランドアイコン＆マスコットギャラリー'), findsOneWidget);
      expect(find.text('GitHub リポジトリ'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('about_brand_gallery_toggle')),
      );
      await tester.tap(find.byKey(const Key('about_brand_gallery_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('クラシックフレイム'), findsOneWidget);
      expect(find.text('8 種類のフレイムライオン・マスコット'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('about_licenses_row')));
      await tester.tap(find.byKey(const Key('about_licenses_row')));
      await tester.pumpAndSettle();
      expect(find.text('すべてのパッケージライセンス'), findsOneWidget);
      expect(find.text('閉じる'), findsOneWidget);
    });

    testWidgets('SourcesPage and DlnaBrowserDialog render Japanese strings', (
      tester,
    ) async {
      final core = _L10nFakeCore(
        sources: const [
          FiraSource(
            id: 1,
            kind: 'smb',
            name: 'Living Room NAS',
            addresses: ['smb://192.168.1.10/movies'],
            rootPath: '',
            enabled: true,
          ),
        ],
      );
      await tester.pumpWidget(
        _wrapLocale(const SourcesPage(), locale: ja, core: core),
      );
      await tester.pumpAndSettle();

      expect(find.text('すべてスキャン'), findsOneWidget);
      expect(find.text('未スキャン'), findsWidgets);

      // Verify grouped Add Media Source sheet renders Japanese labels
      await tester.tap(find.byKey(const Key('sources_add_source_btn')));
      await tester.pumpAndSettle();
      expect(find.text('ローカル自動スキャン'), findsOneWidget);
      expect(find.text('URL を開く'), findsOneWidget);
      expect(find.text('ディスクを開く（BD / DVD / ISO）'), findsOneWidget);
      expect(find.text('DLNA を参照'), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('sources_add_sheet')))).pop();
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        _wrapLocale(const DlnaBrowserDialog(), locale: ja, core: core),
      );
      await tester.pumpAndSettle();
      expect(find.text('DLNA / UPnP メディアサーバーを参照'), findsOneWidget);
      expect(find.text('接続して参照'), findsOneWidget);
    });
  });

  group('Traditional Chinese (zh-Hant) rendering across Settings, About, Sources', () {
    const zhHant = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');

    testWidgets('SettingsPage & AboutSectionCard render Traditional Chinese', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapLocale(const SettingsPage(), locale: zhHant),
      );
      await tester.pumpAndSettle();

      expect(find.text('外觀與 TV 模式'), findsOneWidget);
      expect(find.text('中繼資料刮削（免 Key 開箱可用）'), findsOneWidget);
      expect(find.text('掃描後自動免 Key 連網刮削'), findsOneWidget);

      await tester.pumpWidget(
        _wrapLocale(
          const SingleChildScrollView(child: AboutSectionCard()),
          locale: zhHant,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fira Player · 焰獅影院'), findsOneWidget);
      expect(find.text('軟體更新'), findsOneWidget);
      expect(find.text('診斷與日誌'), findsOneWidget);
      expect(find.text('品牌與開源授權'), findsOneWidget);
      expect(find.text('專案連結'), findsOneWidget);
    });

    testWidgets('SourcesPage renders Traditional Chinese strings', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapLocale(
          const SourcesPage(),
          locale: zhHant,
          core: _L10nFakeCore(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('一鍵掃描本機影片'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sources_more_menu_btn')));
      await tester.pumpAndSettle();
      expect(find.text('開啟連結播放'), findsOneWidget);
      expect(find.text('開啟光碟（藍光 / DVD / ISO）'), findsOneWidget);
      expect(find.text('瀏覽 DLNA'), findsOneWidget);
    });
  });

  group('SyncSettingsCard fira-node Web Dashboard quick-launch', () {
    testWidgets(
      'shows Open fira-node Web Dashboard button when HTTP hub URL is configured and launches base URL',
      (tester) async {
        final launched = <String>[];
        final core = _L10nFakeCore(
          syncConfig: const FiraSyncConfig(
            enabled: true,
            channel: 'http',
            httpUrl: 'https://hub.example.invalid:8787/api/v1/sync',
          ),
        );

        await tester.pumpWidget(
          _wrapLocale(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SyncSettingsCard(
                openUrl: (url) async {
                  launched.add(url);
                  return true;
                },
              ),
            ),
            locale: const Locale('en'),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        final btn = find.byKey(const Key('sync_open_dashboard_btn'));
        expect(btn, findsOneWidget);
        expect(find.text('Open fira-node Web Dashboard'), findsOneWidget);

        await tester.tap(btn);
        await tester.pumpAndSettle();
        expect(launched, ['https://hub.example.invalid:8787/']);
      },
    );

    testWidgets(
      'renders localized fira-node Web Dashboard button in ja and zh-Hant and hides when URL empty',
      (tester) async {
        // Hidden when no URL configured
        await tester.pumpWidget(
          _wrapLocale(
            const SingleChildScrollView(child: SyncSettingsCard()),
            locale: const Locale('ja'),
            core: _L10nFakeCore(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sync_open_dashboard_btn')), findsNothing);

        // Localized in Japanese when configured
        final httpCore = _L10nFakeCore(
          syncConfig: const FiraSyncConfig(
            enabled: true,
            channel: 'http',
            httpUrl: 'http://192.168.1.10:8787',
          ),
        );
        await tester.pumpWidget(
          _wrapLocale(
            const SingleChildScrollView(
              child: SyncSettingsCard(key: ValueKey('sync_ja')),
            ),
            locale: const Locale('ja'),
            core: httpCore,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('fira-node Web ダッシュボードを開く'), findsOneWidget);

        // Localized in Traditional Chinese when configured
        await tester.pumpWidget(
          _wrapLocale(
            const SingleChildScrollView(
              child: SyncSettingsCard(key: ValueKey('sync_zh_hant')),
            ),
            locale: const Locale.fromSubtags(
              languageCode: 'zh',
              scriptCode: 'Hant',
            ),
            core: httpCore,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('開啟 fira-node Web 控制台'), findsOneWidget);
      },
    );
  });
}
