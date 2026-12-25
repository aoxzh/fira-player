import 'dart:io';

import 'package:fira_player/src/features/player/bluray_menu_overlay.dart';
import 'package:fira_player/src/features/player/bluray_runtime.dart';
import 'package:fira_player/src/features/player/disc_menu_interactive_layer.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/settings/bluray_menu_settings_card.dart';
import 'package:fira_player/src/features/sources/bluray_folder_opener.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('zh')}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      theme: firaDarkTheme(),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('Full Blu-ray Disc Menu Runtime & JEP 486 Guard', () {
    test('BlurayMenuSettings defaults & JSON round-trip', () {
      const defaults = BlurayMenuSettings();
      expect(defaults.enableFullDiscMenu, isTrue);
      expect(defaults.regionCode, BlurayRegionCode.regionA);
      expect(defaults.bypassUoRestrictions, isTrue);

      final custom = defaults.copyWith(
        enableFullDiscMenu: false,
        regionCode: BlurayRegionCode.regionC,
        bypassUoRestrictions: false,
        customJavaHome: r'C:\jre21',
        customLibblurayJar: r'C:\bdj\libbluray-j2se-1.5.1.jar',
        keyFilePath: r'C:\aacs\KEYDB.cfg',
      );
      expect(BlurayMenuSettings.fromJson(custom.toJson()), equals(custom));
    });

    test('parseJavaMajorVersion and JEP 486 JVM selector prefer Java 21/17/11/8 over 24+', () {
      expect(parseJavaMajorVersion('1.8.0_402'), 8);
      expect(parseJavaMajorVersion('"17.0.12"'), 17);
      expect(parseJavaMajorVersion('21.0.13.1'), 21);
      expect(parseJavaMajorVersion('25.0.5'), 25);

      final parsed = parseJdkReleaseContent(
        'IMPLEMENTOR="Eclipse Adoptium"\nJAVA_VERSION="21.0.13.1"\n',
      );
      expect(parsed.$1, '21.0.13.1');
      expect(parsed.$2, 21);

      const java25 = JavaRuntimeCandidate(
        javaHome: '/jvm/25',
        jvmLibraryPath: '/jvm/25/jvm',
        versionString: '25.0.5',
        majorVersion: 25,
      );
      const java17 = JavaRuntimeCandidate(
        javaHome: '/jvm/17',
        jvmLibraryPath: '/jvm/17/jvm',
        versionString: '17.0.12',
        majorVersion: 17,
      );
      const java21 = JavaRuntimeCandidate(
        javaHome: '/jvm/21',
        jvmLibraryPath: '/jvm/21/jvm',
        versionString: '21.0.13',
        majorVersion: 21,
      );

      expect(java25.isTooNewForBdj, isTrue);
      expect(java25.isBdjCompatible, isFalse);
      expect(java21.isBdjCompatible, isTrue);

      final (best, tooNew) = selectBestBdjJavaCandidate([java25, java17, java21]);
      expect(best?.majorVersion, 21);
      expect(tooNew?.majorVersion, 25);

      // When ONLY Java 25 is installed, compatible must be null and tooNew must surface Java 25.
      final (onlyNewBest, onlyNewTooNew) = selectBestBdjJavaCandidate([java25]);
      expect(onlyNewBest, isNull);
      expect(onlyNewTooNew?.majorVersion, 25);
    });

    test('discoverBdjJars finds libbluray-j2se and sibling awt-j2se JARs', () {
      final root = Directory.systemTemp.createTempSync('fira_bdj_jars_test_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final sep = Platform.pathSeparator;
      File('${root.path}${sep}libbluray-j2se-1.5.1.jar').writeAsBytesSync(const [1, 2]);
      File('${root.path}${sep}libbluray-awt-j2se-1.5.1.jar').writeAsBytesSync(const [3, 4]);

      final bundle = BlurayRuntimeManager.instance.discoverBdjJars(
        extraSearchDirs: [root.path],
      );
      expect(bundle, isNotNull);
      expect(bundle!.version, '1.5.1');
      expect(bundle.hasAwtJar, isTrue);
      expect(bundle.j2seJarPath, endsWith('libbluray-j2se-1.5.1.jar'));
      expect(bundle.awtJarPath, endsWith('libbluray-awt-j2se-1.5.1.jar'));
    });

    test('discoverJavaCandidates inspects nested JRE release files and JVM libraries', () {
      final root = Directory.systemTemp.createTempSync('fira_jre_scan_test_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final sep = Platform.pathSeparator;
      final jreHome = Directory('${root.path}${sep}jdk-21.0.13-jre')..createSync();
      File('${jreHome.path}${sep}release').writeAsStringSync('JAVA_VERSION="21.0.13"\n');
      final jvmFile = Platform.isWindows
          ? File('${jreHome.path}${sep}bin${sep}server${sep}jvm.dll')
          : (Platform.isMacOS
                ? File('${jreHome.path}/lib/server/libjvm.dylib')
                : File('${jreHome.path}/lib/server/libjvm.so'));
      jvmFile.parent.createSync(recursive: true);
      jvmFile.writeAsBytesSync(const [0x4D, 0x5A]);

      final found = BlurayRuntimeManager.instance.discoverJavaCandidates(
        customJavaHome: root.path,
      );
      final hit = found.where((c) => c.javaHome == jreHome.path).firstOrNull;
      expect(hit, isNotNull);
      expect(hit!.majorVersion, 21);
      expect(hit.isBdjCompatible, isTrue);
    });

    test('classifyMpvBlurayLog surfaces JVM, JEP 486, JAR, AACS and libbluray errors', () {
      expect(
        classifyMpvBlurayLog(
          'bd',
          'This disc uses BD-J menus, but no Java VM was found.',
        )?.kind,
        BlurayDiagnosticKind.missingJvm,
      );
      expect(
        classifyMpvBlurayLog(
          'bd/libbluray',
          'java.lang.NoSuchMethodException: java.lang.System.implSetSecurityManager(java.lang.SecurityManager)',
        )?.kind,
        BlurayDiagnosticKind.javaTooNewForBdj,
      );
      expect(
        classifyMpvBlurayLog(
          'bd',
          'Its BD-J jar (libbluray-j2se-1.5.2.jar) is most likely missing.',
        )?.kind,
        BlurayDiagnosticKind.missingBdjJar,
      );
      expect(
        classifyMpvBlurayLog(
          'bd',
          'AACS encryption detected but cannot find libaacs.',
        )?.kind,
        BlurayDiagnosticKind.aacsEncrypted,
      );
      expect(
        classifyMpvBlurayLog(
          'stream',
          'No protocol handler found to open URL bd://menu',
        )?.kind,
        BlurayDiagnosticKind.libblurayUnavailable,
      );
      expect(classifyMpvBlurayLog('cplayer', 'Playback started'), isNull);
    });

    test('detectLocalBlurayRoot resolves disc root from BDMV files and subfolders', () {
      final root = Directory.systemTemp.createTempSync('fira_bdmv_deep_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final sep = Platform.pathSeparator;
      final disc = Directory('${root.path}${sep}MyDisc')..createSync();
      final bdmv = Directory('${disc.path}${sep}BDMV')..createSync();
      final playlistDir = Directory('${bdmv.path}${sep}PLAYLIST')..createSync();
      final streamDir = Directory('${bdmv.path}${sep}STREAM')..createSync();
      final idxFile = File('${bdmv.path}${sep}index.bdmv')..writeAsBytesSync(const [1]);
      final mplsFile = File('${playlistDir.path}${sep}00800.mpls')..writeAsBytesSync(const [1]);
      final m2tsFile = File('${streamDir.path}${sep}00001.m2ts')..writeAsBytesSync(const [1]);

      expect(detectLocalBlurayRoot(disc.path), disc.path);
      expect(detectLocalBlurayRoot(bdmv.path), disc.path);
      expect(detectLocalBlurayRoot(idxFile.path), disc.path);
      expect(detectLocalBlurayRoot(mplsFile.path), disc.path);
      expect(detectLocalBlurayRoot(m2tsFile.path), disc.path);
    });

    test('probeLibmpvBinaryForBluray detects libbluray markers accurately', () {
      final tmp = Directory.systemTemp.createTempSync('fira_mpv_probe_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final withBluray = File('${tmp.path}${Platform.pathSeparator}good.dll')
        ..writeAsStringSync('...libbluray...LIBBLURAY_CP...');
      final withoutBluray = File('${tmp.path}${Platform.pathSeparator}plain.dll')
        ..writeAsStringSync('...mpv without bluray...');

      expect(
        BlurayRuntimeManager.instance.probeLibmpvBinaryForBluray(withBluray.path),
        isTrue,
      );
      expect(
        BlurayRuntimeManager.instance.probeLibmpvBinaryForBluray(withoutBluray.path),
        isFalse,
      );
    });
  });

  group('Interactive Disc Menu Layer, Color Keys & Settings Card UI', () {
    test('dispatchPlayerKeyShortcut maps F1-F4 to Blu-ray BD-J color keys when menu active', () {
      final cmds = <BlurayDiscNavCommand>[];
      void sendKey(LogicalKeyboardKey key) {
        dispatchPlayerKeyShortcut(
          KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.f1,
            logicalKey: key,
            timeStamp: Duration.zero,
          ),
          locked: false,
          onToggleStatsHud: () {},
          onToggleLock: () {},
          onExit: () {},
          onRevealLockHint: () {},
          onPlayOrPause: () {},
          onSeekRelative: (_) {},
          onVolumeDelta: (_) {},
          onToggleMute: () {},
          onToggleDanmaku: () {},
          onSkipActiveSegment: () {},
          onNextEpisode: () {},
          onPreviousEpisode: () {},
          onCaptureScreenshot: () {},
          onStepSpeed: (_) {},
          onStepFrame: (_) {},
          discMenuInteractiveMode: true,
          onDiscNavKey: cmds.add,
        );
      }

      sendKey(LogicalKeyboardKey.f1);
      sendKey(LogicalKeyboardKey.f2);
      sendKey(LogicalKeyboardKey.f3);
      sendKey(LogicalKeyboardKey.f4);
      expect(cmds, [
        BlurayDiscNavCommand.red,
        BlurayDiscNavCommand.green,
        BlurayDiscNavCommand.yellow,
        BlurayDiscNavCommand.blue,
      ]);
    });

    testWidgets('DiscMenuInteractiveLayer toggles BD-J color bar, collapses banner & handles right-click popup', (
      tester,
    ) async {
      final navCmds = <BlurayDiscNavCommand>[];
      await tester.pumpWidget(
        _wrapApp(
          SizedBox(
            width: 900,
            height: 500,
            child: DiscMenuInteractiveLayer(
              active: true,
              discKind: OpticalDiscKind.bluray,
              isBdj: true,
              videoFit: BoxFit.contain,
              videoWidth: 1920,
              videoHeight: 1080,
              topPad: 0,
              onMouseMove: (_) {},
              onMouseClick: (_) {},
              onDiscNav: navCmds.add,
              onOpenTitleList: () {},
              onExitInteractive: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open BD-J color bar & tap Red key
      await tester.tap(find.byKey(const Key('disc_menu_banner_colors_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('disc_menu_color_red_btn')));
      expect(navCmds, contains(BlurayDiscNavCommand.red));

      // Collapse & re-expand floating disc bar
      await tester.tap(find.byKey(const Key('disc_menu_banner_collapse_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('disc_menu_banner_expand_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('disc_menu_banner_expand_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('disc_menu_interactive_banner')), findsOneWidget);

      // Right-click on video surface triggers Blu-ray popup menu
      await tester.tapAt(
        const Offset(450, 350),
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      expect(navCmds, contains(BlurayDiscNavCommand.popup));
    });

    testWidgets('BlurayMenuSettingsCard shows JEP 486 warning and updates Region & toggles', (
      tester,
    ) async {
      const status = BlurayRuntimeStatus(
        hasLibbluray: true,
        libmpvPath: r'C:\app\libmpv-2.dll',
        javaReadiness: BlurayJavaReadiness.incompatibleTooNew,
        incompatibleJava: JavaRuntimeCandidate(
          javaHome: r'C:\java25',
          jvmLibraryPath: r'C:\java25\bin\server\jvm.dll',
          versionString: '25.0.5',
          majorVersion: 25,
        ),
        bdjJars: BdjJarBundle(
          j2seJarPath: r'C:\app\bdj\libbluray-j2se-1.5.1.jar',
          awtJarPath: r'C:\app\bdj\libbluray-awt-j2se-1.5.1.jar',
          version: '1.5.1',
        ),
      );

      await tester.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(
            child: BlurayMenuSettingsCard(statusOverride: status),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_bluray_menu_card')), findsOneWidget);
      expect(find.textContaining('25.0.5'), findsOneWidget);
      expect(find.byKey(const Key('settings_bluray_region_a')), findsOneWidget);
      expect(find.byKey(const Key('settings_bluray_region_b')), findsOneWidget);
      expect(find.byKey(const Key('settings_bluray_region_c')), findsOneWidget);
      expect(find.byKey(const Key('settings_bluray_install_bdj_btn')), findsOneWidget);
    });

    testWidgets('BlurayMenuOverlay remote exposes Red/Green/Yellow/Blue & Title Menu buttons', (
      tester,
    ) async {
      final cmds = <BlurayDiscNavCommand>[];
      await tester.pumpWidget(
        _wrapApp(
          BlurayMenuOverlay(
            data: const BlurayDiscMenuData(
              discTitle: 'BD-J Disc',
              hasHdmvMenu: true,
              hasBdjMenu: true,
              isNativeBdUri: true,
            ),
            initialMode: BlurayMenuMode.discNavRemote,
            onDiscNav: cmds.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('discnav_color_blue')));
      await tester.tap(find.byKey(const Key('discnav_color_blue')));
      await tester.ensureVisible(find.byKey(const Key('discnav_title_menu')));
      await tester.tap(find.byKey(const Key('discnav_title_menu')));
      expect(cmds, [BlurayDiscNavCommand.blue, BlurayDiscNavCommand.titleMenu]);
    });
  });
}
