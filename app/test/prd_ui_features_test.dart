import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/person_detail_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/platform/external_player.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  UiProfile? uiProfile,
}) {
  Widget body = child;
  if (uiProfile != null) {
    body = UiProfileScope(profile: uiProfile, child: body);
  }
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: body,
    ),
  );
}

PersonDetailData _samplePerson() {
  return const PersonDetailData(
    name: 'Denis Villeneuve',
    originalName: '丹尼斯·维伦纽瓦',
    roles: [PersonRole.director, PersonRole.writer],
    biography:
        'Canadian filmmaker celebrated for atmospheric science fiction and '
        'large-format visual storytelling including Arrival, Blade Runner 2049, '
        'and the Dune saga.',
    credits: [
      PersonCreditEntry(
        itemId: 101,
        uid: 'movie:dune-2',
        kind: 'movie',
        title: 'Dune: Part Two',
        year: 2024,
        rating: 8.6,
        role: PersonRole.director,
        character: 'Director',
        resolutionBadge: '4K',
        hdrBadge: 'DV',
        videoCodec: 'hevc',
        isWatched: true,
      ),
      PersonCreditEntry(
        itemId: 102,
        uid: 'movie:arrival',
        kind: 'movie',
        title: 'Arrival',
        year: 2016,
        rating: 8.0,
        role: PersonRole.director,
        resolutionBadge: '1080P',
        progressFraction: 0.45,
      ),
      PersonCreditEntry(
        itemId: 201,
        uid: 'series:dune-prophecy',
        kind: 'series',
        title: 'Dune: Prophecy',
        year: 2024,
        rating: 7.5,
        role: PersonRole.producer,
        childCount: 6,
      ),
    ],
  );
}

void main() {
  group('4-Language i18n (PRD 4.5)', () {
    test('supportedLocales includes en, zh, zh_Hant, zh_TW, and ja', () {
      const locales = AppLocalizations.supportedLocales;
      expect(locales, contains(const Locale('en')));
      expect(locales, contains(const Locale('zh')));
      expect(
        locales,
        contains(const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')),
      );
      expect(locales, contains(const Locale('zh', 'TW')));
      expect(locales, contains(const Locale('ja')));
    });

    testWidgets('loads en, zh, zh_Hant, and ja with distinct PRD feature keys', (
      tester,
    ) async {
      final cases = <Locale, Map<String, String>>{
        const Locale('en'): {
          'personTitle': 'Cast & Crew',
          'externalPlayerTitle': 'External Player',
          'tvModeTitle': 'TV 10-Foot Mode',
          'skipIntroButton': 'Skip Intro',
          'aiSubtitleTitle': 'AI Bilingual Subtitles',
          'nfoWritebackTitle': 'NFO & Artwork Writeback',
          'firaNodeTitle': 'Fira Node (Optional Server)',
          'knownFor': '3 titles in library',
          'launched': 'Opened in mpv',
        },
        const Locale('zh'): {
          'personTitle': '演职员',
          'externalPlayerTitle': '外部播放器',
          'tvModeTitle': 'TV 大屏遥控模式',
          'skipIntroButton': '跳过片头',
          'aiSubtitleTitle': 'AI 双语字幕翻译',
          'nfoWritebackTitle': 'NFO 与海报写回',
          'firaNodeTitle': 'Fira Node 无头节点（可选）',
          'knownFor': '片库共 3 部作品',
          'launched': '已在 mpv 中打开',
        },
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'): {
          'personTitle': '演職員',
          'externalPlayerTitle': '外部播放器',
          'tvModeTitle': 'TV 大螢幕遙控模式',
          'skipIntroButton': '略過片頭',
          'aiSubtitleTitle': 'AI 雙語字幕翻譯',
          'nfoWritebackTitle': 'NFO 與海報寫回',
          'firaNodeTitle': 'Fira Node 無頭節點（選用）',
          'knownFor': '片庫共 3 部作品',
          'launched': '已在 mpv 中開啟',
        },
        const Locale('ja'): {
          'personTitle': 'キャスト・スタッフ',
          'externalPlayerTitle': '外部プレイヤー',
          'tvModeTitle': 'TV 10フィートモード',
          'skipIntroButton': 'イントロをスキップ',
          'aiSubtitleTitle': 'AI バイリンガル字幕翻訳',
          'nfoWritebackTitle': 'NFO・アートワーク書き戻し',
          'firaNodeTitle': 'Fira Node（任意サーバー）',
          'knownFor': 'ライブラリ内 3 作品',
          'launched': 'mpv で開きました',
        },
      };

      for (final entry in cases.entries) {
        late AppLocalizations captured;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) {
                captured = AppLocalizations.of(context);
                return const SizedBox.shrink();
              },
            ),
            locale: entry.key,
          ),
        );
        await tester.pumpAndSettle();

        final expected = entry.value;
        expect(captured.personTitle, expected['personTitle']);
        expect(captured.externalPlayerTitle, expected['externalPlayerTitle']);
        expect(captured.tvModeTitle, expected['tvModeTitle']);
        expect(captured.skipIntroButton, expected['skipIntroButton']);
        expect(captured.aiSubtitleTitle, expected['aiSubtitleTitle']);
        expect(captured.nfoWritebackTitle, expected['nfoWritebackTitle']);
        expect(captured.firaNodeTitle, expected['firaNodeTitle']);
        expect(captured.personKnownForCount(3), expected['knownFor']);
        expect(captured.externalPlayerLaunched('mpv'), expected['launched']);
      }
    });
  });

  group('PersonDetailPage (LIB-08)', () {
    test('PersonCreditEntry.fromMediaItem maps fields and progress cleanly', () {
      const item = FiraMediaItem(
        id: 7,
        uid: 'movie:interstellar',
        kind: 'movie',
        title: 'Interstellar',
        year: 2014,
        rating: 8.7,
        durationMs: 10000,
        resolutionBadge: '4K',
        hdrBadge: 'HDR10',
        videoCodec: 'hevc',
        positionMs: 2500,
        isWatched: false,
        isFavorite: true,
        childCount: 0,
      );

      final entry = PersonCreditEntry.fromMediaItem(
        item,
        role: PersonRole.actor,
        character: 'Cooper',
      );
      expect(entry.itemId, 7);
      expect(entry.title, 'Interstellar');
      expect(entry.role, PersonRole.actor);
      expect(entry.character, 'Cooper');
      expect(entry.progressFraction, closeTo(0.25, 0.0001));
      expect(entry.isMovie, isTrue);
    });

    testWidgets('renders person details, filters movies/series, and fires tap', (
      tester,
    ) async {
      PersonCreditEntry? tapped;
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapApp(
          PersonDetailPage(
            person: _samplePerson(),
            onCreditTap: (credit) => tapped = credit,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Denis Villeneuve'), findsOneWidget);
      expect(find.text('丹尼斯·维伦纽瓦'), findsOneWidget);
      expect(find.text('Director'), findsNWidgets(2));
      expect(find.text('Writer'), findsOneWidget);
      expect(find.text('3 titles in library'), findsOneWidget);
      expect(find.text('Dune: Part Two'), findsOneWidget);
      expect(find.text('Arrival'), findsOneWidget);
      expect(find.text('Dune: Prophecy'), findsOneWidget);
      expect(find.text('Watched'), findsOneWidget);
      expect(find.text('8.6'), findsOneWidget);

      // Filter to Movies only
      await tester.tap(find.text('Movies (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Dune: Part Two'), findsOneWidget);
      expect(find.text('Arrival'), findsOneWidget);
      expect(find.text('Dune: Prophecy'), findsNothing);

      // Filter to Series only and tap
      await tester.tap(find.text('Series (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Dune: Prophecy'), findsOneWidget);
      expect(find.text('Arrival'), findsNothing);

      await tester.tap(find.text('Dune: Prophecy'));
      await tester.pumpAndSettle();
      expect(tapped?.itemId, 201);
      expect(tapped?.uid, 'series:dune-prophecy');
    });

    testWidgets('renders empty state when person has no credits in library', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const PersonDetailPage(
            person: PersonDetailData(
              name: 'Hayao Miyazaki',
              roles: [PersonRole.director],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Hayao Miyazaki'), findsOneWidget);
      expect(
        find.text('No matching titles found in your library'),
        findsOneWidget,
      );
    });
  });

  group('TV 10-Foot Mode & D-Pad Focus (PRD 4.5.3)', () {
    test('UiProfileResolver resolves mobile, tablet, desktop, tv & override', () {
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(390, 844),
          platform: TargetPlatform.iOS,
        ),
        UiProfile.mobile,
      );
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(820, 1180),
          platform: TargetPlatform.iOS,
        ),
        UiProfile.tablet,
      );
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(1440, 900),
          platform: TargetPlatform.windows,
        ),
        UiProfile.desktop,
      );
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(1920, 1080),
          platform: TargetPlatform.android,
          hasTouchScreen: false,
        ),
        UiProfile.tv,
      );
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(1440, 900),
          platform: TargetPlatform.windows,
          userOverride: UiProfile.tv,
        ),
        UiProfile.tv,
      );
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(1280, 720),
          platform: TargetPlatform.linux,
          isTelevisionHint: true,
        ),
        UiProfile.tv,
      );
    });

    test('uiProfileOverrideProvider toggles TV override cleanly', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(uiProfileOverrideProvider), isNull);
      container.read(uiProfileOverrideProvider.notifier).toggleTvMode();
      expect(container.read(uiProfileOverrideProvider), UiProfile.tv);
      container.read(uiProfileOverrideProvider.notifier).toggleTvMode();
      expect(container.read(uiProfileOverrideProvider), isNull);
    });

    testWidgets(
      'TvFocusableCard handles focus scaling, glowing ring, and D-Pad activation',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);
        var focused = false;
        var activations = 0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: ListView(
                children: [
                  TvFocusableCard(
                    focusNode: focusNode,
                    useGoldRing: true,
                    focusedScale: 1.08,
                    onFocusChange: (value) => focused = value,
                    onActivate: () => activations++,
                    child: const SizedBox(
                      height: 120,
                      child: Center(child: Text('Featured Poster')),
                    ),
                  ),
                ],
              ),
            ),
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pumpAndSettle();
        expect(focused, isTrue);

        final scaleWidget = tester.widget<AnimatedScale>(
          find.byType(AnimatedScale),
        );
        expect(scaleWidget.scale, closeTo(1.08, 0.001));

        // D-Pad Select activates the card
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        expect(activations, 1);

        // Keyboard Enter also activates the card
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(activations, 2);
      },
    );

    testWidgets(
      'TvNavRail supports D-Pad up/down selection and right/left stage traversal',
      (tester) async {
        var selectedIndex = 0;
        var stageActivated = 0;
        final stageFocus = FocusNode();
        addTearDown(stageFocus.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (context, setState) {
                return Scaffold(
                  body: TvNavRail(
                    selectedIndex: selectedIndex,
                    onDestinationSelected: (idx) =>
                        setState(() => selectedIndex = idx),
                    destinations: const [
                      TvNavDestination(
                        icon: Icons.home_outlined,
                        selectedIcon: Icons.home_rounded,
                        label: 'Home',
                      ),
                      TvNavDestination(
                        icon: Icons.video_library_outlined,
                        selectedIcon: Icons.video_library_rounded,
                        label: 'Library',
                      ),
                    ],
                    child: Center(
                      child: TvFocusableCard(
                        focusNode: stageFocus,
                        onActivate: () => stageActivated++,
                        child: const SizedBox(
                          width: 220,
                          height: 140,
                          child: Center(child: Text('Stage Card')),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        // Tap first destination to focus rail, then D-Pad down + Enter -> Library
        await tester.tap(find.byIcon(Icons.home_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Library'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(selectedIndex, 1);

        // ArrowRight moves focus from rail to content stage
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(stageFocus.hasFocus, isTrue);

        // Enter activates the focused stage card
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(stageActivated, 1);

        // ArrowLeft from stage returns focus back to rail
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(stageFocus.hasFocus, isFalse);
      },
    );
  });

  group('External Player Escape Hatch (PLY-12)', () {
    test('registry exposes expected players per operating system', () {
      final winIds = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.windows,
      ).map((p) => p.id);
      expect(
        winIds,
        containsAll([
          ExternalPlayerId.mpv,
          ExternalPlayerId.potPlayer,
          ExternalPlayerId.vlc,
        ]),
      );

      final macIds = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.macos,
      ).map((p) => p.id);
      expect(
        macIds,
        containsAll([
          ExternalPlayerId.iina,
          ExternalPlayerId.mpv,
          ExternalPlayerId.vlc,
        ]),
      );

      final linuxIds = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.linux,
      ).map((p) => p.id);
      expect(
        linuxIds,
        containsAll([ExternalPlayerId.mpv, ExternalPlayerId.vlc]),
      );

      final androidIds = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.android,
      ).map((p) => p.id);
      expect(
        androidIds,
        containsAll([
          ExternalPlayerId.mxPlayer,
          ExternalPlayerId.vlc,
          ExternalPlayerId.systemChooser,
        ]),
      );
    });

    test('builds safe per-player argument arrays without shell execution', () {
      final mpv = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.windows,
      ).firstWhere((p) => p.id == ExternalPlayerId.mpv);
      final pot = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.windows,
      ).firstWhere((p) => p.id == ExternalPlayerId.potPlayer);
      final vlc = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.linux,
      ).firstWhere((p) => p.id == ExternalPlayerId.vlc);
      final iina = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.macos,
      ).firstWhere((p) => p.id == ExternalPlayerId.iina);

      const req = ExternalPlayerLaunchRequest(
        mediaTarget: 'http://127.0.0.1:49210/stream/42?token=abc',
        subtitlePath: r'D:\Movies\Dune.zh.ass',
        title: 'Dune: Part Two',
      );

      final mpvCmd = buildExternalPlayerCommand(
        descriptor: mpv,
        executable: r'C:\Program Files\mpv\mpv.exe',
        request: req,
        platform: ExternalPlayerPlatform.windows,
      );
      expect(mpvCmd.usesShell, isFalse);
      expect(mpvCmd.arguments, [
        '--force-window=yes',
        '--force-media-title=Dune: Part Two',
        r'--sub-file=D:\Movies\Dune.zh.ass',
        '--',
        'http://127.0.0.1:49210/stream/42?token=abc',
      ]);

      final potCmd = buildExternalPlayerCommand(
        descriptor: pot,
        executable: r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini64.exe',
        request: req,
        platform: ExternalPlayerPlatform.windows,
      );
      expect(potCmd.usesShell, isFalse);
      expect(potCmd.arguments, [
        'http://127.0.0.1:49210/stream/42?token=abc',
        r'/sub=D:\Movies\Dune.zh.ass',
      ]);

      final vlcCmd = buildExternalPlayerCommand(
        descriptor: vlc,
        executable: '/usr/bin/vlc',
        request: const ExternalPlayerLaunchRequest(
          mediaTarget: '/mnt/nas/movie.mkv',
          subtitlePath: '/mnt/nas/movie.srt',
          title: 'Movie',
        ),
        platform: ExternalPlayerPlatform.linux,
      );
      expect(vlcCmd.usesShell, isFalse);
      expect(vlcCmd.arguments, [
        '--sub-file=/mnt/nas/movie.srt',
        '--meta-title=Movie',
        '--',
        '/mnt/nas/movie.mkv',
      ]);

      final iinaCmd = buildExternalPlayerCommand(
        descriptor: iina,
        executable: '/Applications/IINA.app/Contents/MacOS/iina-cli',
        request: const ExternalPlayerLaunchRequest(
          mediaTarget: '/Volumes/NAS/anime.mkv',
          subtitlePath: '/Volumes/NAS/anime.ass',
        ),
        platform: ExternalPlayerPlatform.macos,
      );
      expect(iinaCmd.usesShell, isFalse);
      expect(iinaCmd.arguments, [
        '--mpv-sub-file=/Volumes/NAS/anime.ass',
        '--',
        '/Volumes/NAS/anime.mkv',
      ]);
    });

    test('prevents command, option, control-char, and URI scheme injection', () {
      final mpv = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.linux,
      ).firstWhere((p) => p.id == ExternalPlayerId.mpv);
      final pot = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.windows,
      ).firstWhere((p) => p.id == ExternalPlayerId.potPlayer);

      // Shell metacharacters stay inert inside a single positional argument after `--`
      final metaCmd = buildExternalPlayerCommand(
        descriptor: mpv,
        executable: '/usr/bin/mpv',
        request: const ExternalPlayerLaunchRequest(
          mediaTarget: r'/media/video; rm -rf / && $(whoami).mkv',
        ),
        platform: ExternalPlayerPlatform.linux,
      );
      expect(metaCmd.usesShell, isFalse);
      expect(metaCmd.arguments.last, r'/media/video; rm -rf / && $(whoami).mkv');
      expect(metaCmd.arguments[metaCmd.arguments.length - 2], '--');

      // Relative dash-prefixed filename is neutralized with `./`
      final dashCmd = buildExternalPlayerCommand(
        descriptor: mpv,
        executable: '/usr/bin/mpv',
        request: const ExternalPlayerLaunchRequest(
          mediaTarget: '--script=evil.lua',
        ),
        platform: ExternalPlayerPlatform.linux,
      );
      expect(dashCmd.arguments.last, './--script=evil.lua');

      // Rejects NUL and newline injection
      expect(
        () => buildExternalPlayerCommand(
          descriptor: mpv,
          executable: '/usr/bin/mpv',
          request: const ExternalPlayerLaunchRequest(
            mediaTarget: '/media/good.mkv\n--script=evil.lua',
          ),
          platform: ExternalPlayerPlatform.linux,
        ),
        throwsFormatException,
      );
      expect(
        () => buildExternalPlayerCommand(
          descriptor: mpv,
          executable: '/usr/bin/mpv',
          request: const ExternalPlayerLaunchRequest(
            mediaTarget: '/media/good.mkv',
            subtitlePath: '/media/sub.srt\x00bad',
          ),
          platform: ExternalPlayerPlatform.linux,
        ),
        throwsFormatException,
      );

      // Rejects dangerous URI schemes
      expect(
        () => buildExternalPlayerCommand(
          descriptor: mpv,
          executable: '/usr/bin/mpv',
          request: const ExternalPlayerLaunchRequest(
            mediaTarget: 'javascript:alert(1)',
          ),
          platform: ExternalPlayerPlatform.linux,
        ),
        throwsFormatException,
      );

      // Rejects switch-like `/` target for PotPlayer on Windows
      expect(
        () => buildExternalPlayerCommand(
          descriptor: pot,
          executable: r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini64.exe',
          request: const ExternalPlayerLaunchRequest(
            mediaTarget: '/autoplay',
          ),
          platform: ExternalPlayerPlatform.windows,
        ),
        throwsFormatException,
      );
    });

    test('detectInstalledPlayers resolves absolute, PATH, and custom paths', () {
      const existing = <String>{
        r'C:\tools\mpv.exe',
        r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini64.exe',
        r'D:\Apps\MyPlayer\player.exe',
      };

      final detected = detectInstalledPlayers(
        platform: ExternalPlayerPlatform.windows,
        customExecutablePath: r'D:\Apps\MyPlayer\player.exe',
        environment: const {'PATH': r'C:\Windows\System32;C:\tools'},
        fileExists: existing.contains,
      );

      expect(
        detected.map((d) => d.descriptor.id),
        [
          ExternalPlayerId.mpv,
          ExternalPlayerId.potPlayer,
          ExternalPlayerId.custom,
        ],
      );
      expect(detected.first.resolvedExecutable, r'C:\tools\mpv.exe');
      expect(detected.every((d) => d.isAvailable), isTrue);
    });

    test('launchExternalPlayer executes safely and reports structured errors', () async {
      final mpv = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.linux,
      ).firstWhere((p) => p.id == ExternalPlayerId.mpv);
      final mx = ExternalPlayerRegistry.playersForPlatform(
        ExternalPlayerPlatform.android,
      ).firstWhere((p) => p.id == ExternalPlayerId.mxPlayer);

      String? launchedExe;
      List<String>? launchedArgs;

      final ok = await launchExternalPlayer(
        descriptor: mpv,
        request: const ExternalPlayerLaunchRequest(
          mediaTarget: 'http://127.0.0.1:5000/video.mkv',
          subtitlePath: '/tmp/sub.ass',
        ),
        platform: ExternalPlayerPlatform.linux,
        environment: const {'PATH': '/usr/bin'},
        fileExists: (p) => p == '/usr/bin/mpv',
        processStarter: (exe, args) async {
          launchedExe = exe;
          launchedArgs = args;
        },
      );
      expect(ok.ok, isTrue);
      expect(launchedExe, '/usr/bin/mpv');
      expect(launchedArgs, contains('--sub-file=/tmp/sub.ass'));
      expect(launchedArgs?.last, 'http://127.0.0.1:5000/video.mkv');

      // Missing executable -> playerNotFound
      final missing = await launchExternalPlayer(
        descriptor: mpv,
        request: const ExternalPlayerLaunchRequest(mediaTarget: '/a.mkv'),
        platform: ExternalPlayerPlatform.linux,
        environment: const {'PATH': ''},
        fileExists: (_) => false,
      );
      expect(missing.ok, isFalse);
      expect(missing.errorCode, ExternalPlayerErrorCode.playerNotFound);

      // Platform mismatch -> unsupportedPlatform
      final wrongOs = await launchExternalPlayer(
        descriptor: mx,
        request: const ExternalPlayerLaunchRequest(mediaTarget: '/a.mkv'),
        platform: ExternalPlayerPlatform.windows,
      );
      expect(wrongOs.ok, isFalse);
      expect(wrongOs.errorCode, ExternalPlayerErrorCode.unsupportedPlatform);

      // Android intent launch path
      ExternalPlayerIntentPayload? capturedIntent;
      final androidOk = await launchExternalPlayer(
        descriptor: mx,
        request: const ExternalPlayerLaunchRequest(
          mediaTarget: 'http://127.0.0.1:4100/stream/1',
          subtitlePath: '/sdcard/sub.srt',
          title: 'Episode 1',
        ),
        platform: ExternalPlayerPlatform.android,
        androidIntentLauncher: (payload) async {
          capturedIntent = payload;
          return true;
        },
      );
      expect(androidOk.ok, isTrue);
      expect(capturedIntent?.packageName, 'com.mxtech.videoplayer.ad');
      expect(capturedIntent?.uri, 'http://127.0.0.1:4100/stream/1');
      expect(capturedIntent?.subtitleUri, '/sdcard/sub.srt');
    });
  });
}
