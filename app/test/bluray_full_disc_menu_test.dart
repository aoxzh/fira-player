import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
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

    test('bundled bdj/jre and JAR discovery works across Windows, macOS .app, Linux AppImage/tarball, and Android layouts', () {
      final root = Directory.systemTemp.createTempSync('fira_bdj_layouts_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final sep = Platform.pathSeparator;

      void writeJars(String dirPath) {
        Directory(dirPath).createSync(recursive: true);
        File('$dirPath${sep}libbluray-j2se-1.5.1.jar').writeAsBytesSync(const [1]);
        File('$dirPath${sep}libbluray-awt-j2se-1.5.1.jar').writeAsBytesSync(const [2]);
      }

      void writeJre(String jreRoot, List<String> jvmRelSegments, String version) {
        Directory(jreRoot).createSync(recursive: true);
        File('$jreRoot${sep}release').writeAsStringSync('JAVA_VERSION="$version"\n');
        final jvmFile = File([jreRoot, ...jvmRelSegments].join(sep));
        jvmFile.parent.createSync(recursive: true);
        jvmFile.writeAsBytesSync(const [0x7F, 0x45, 0x4C, 0x46]);
      }

      // 1. Windows: <exeDir>/bdj/jre & <exeDir>/bdj/
      final winExe = '${root.path}${sep}win${sep}fira_player.exe';
      File(winExe)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(const [1]);
      writeJre('${root.path}${sep}win${sep}bdj${sep}jre', const ['bin', 'server', 'jvm.dll'], '21.0.7');
      writeJars('${root.path}${sep}win${sep}bdj');

      final winJreDirs = resolveBundledBdjJreDirs(executablePath: winExe, hostOs: BlurayHostOs.windows);
      final winJarDirs = resolveBundledBdjJarDirs(executablePath: winExe, hostOs: BlurayHostOs.windows);
      final winJres = BlurayRuntimeManager.instance.discoverJavaCandidates(
        bundledRoots: winJreDirs,
        hostOs: BlurayHostOs.windows,
        includeSystemPaths: false,
      );
      final winJars = BlurayRuntimeManager.instance.discoverBdjJars(
        bundledSearchDirs: winJarDirs,
        hostOs: BlurayHostOs.windows,
        includeSystemPaths: false,
      );
      expect(winJres.length, 1);
      expect(winJres.first.isBundled, isTrue);
      expect(winJres.first.javaSource, BlurayJavaSource.bundled);
      expect(winJres.first.majorVersion, 21);
      expect(winJars?.isBundled, isTrue);
      expect(winJars?.hasAwtJar, isTrue);

      // 2. macOS .app: <exeDir>/../Resources/bdj/jre & <exeDir>/../Resources/bdj/
      final macExe = '${root.path}${sep}Fira.app${sep}Contents${sep}MacOS${sep}fira_player';
      File(macExe)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(const [1]);
      final macRes = '${root.path}${sep}Fira.app${sep}Contents${sep}Resources';
      writeJre('$macRes${sep}bdj${sep}jre', const ['lib', 'server', 'libjvm.dylib'], '21.0.7');
      writeJars('$macRes${sep}bdj');

      final macJreDirs = resolveBundledBdjJreDirs(executablePath: macExe, hostOs: BlurayHostOs.macos);
      final macJarDirs = resolveBundledBdjJarDirs(executablePath: macExe, hostOs: BlurayHostOs.macos);
      final macJres = BlurayRuntimeManager.instance.discoverJavaCandidates(
        bundledRoots: macJreDirs,
        hostOs: BlurayHostOs.macos,
        includeSystemPaths: false,
      );
      final macJars = BlurayRuntimeManager.instance.discoverBdjJars(
        bundledSearchDirs: macJarDirs,
        hostOs: BlurayHostOs.macos,
        includeSystemPaths: false,
      );
      expect(macJres.length, 1);
      expect(macJres.first.isBundled, isTrue);
      expect(macJres.first.majorVersion, 21);
      expect(macJars?.isBundled, isTrue);

      // 3. Linux AppImage / tarball: ../share/bdj/jre and ../lib/bdj/jre
      final linuxShareExe = '${root.path}${sep}linux_share${sep}usr${sep}bin${sep}fira_player';
      File(linuxShareExe)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(const [1]);
      writeJre(
        '${root.path}${sep}linux_share${sep}usr${sep}share${sep}bdj${sep}jre',
        const ['lib', 'server', 'libjvm.so'],
        '21.0.7',
      );
      writeJars('${root.path}${sep}linux_share${sep}usr${sep}share${sep}bdj');

      final linuxShareJres = BlurayRuntimeManager.instance.discoverJavaCandidates(
        bundledRoots: resolveBundledBdjJreDirs(executablePath: linuxShareExe, hostOs: BlurayHostOs.linux),
        hostOs: BlurayHostOs.linux,
        includeSystemPaths: false,
      );
      final linuxShareJars = BlurayRuntimeManager.instance.discoverBdjJars(
        bundledSearchDirs: resolveBundledBdjJarDirs(executablePath: linuxShareExe, hostOs: BlurayHostOs.linux),
        hostOs: BlurayHostOs.linux,
        includeSystemPaths: false,
      );
      expect(linuxShareJres.length, 1);
      expect(linuxShareJres.first.isBundled, isTrue);
      expect(linuxShareJars?.isBundled, isTrue);

      final linuxLibExe = '${root.path}${sep}linux_lib${sep}usr${sep}bin${sep}fira_player';
      File(linuxLibExe)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(const [1]);
      writeJre(
        '${root.path}${sep}linux_lib${sep}usr${sep}lib${sep}bdj${sep}jre',
        const ['lib', 'server', 'libjvm.so'],
        '21.0.7',
      );
      writeJars('${root.path}${sep}linux_lib${sep}usr${sep}lib${sep}bdj');

      final linuxLibJres = BlurayRuntimeManager.instance.discoverJavaCandidates(
        bundledRoots: resolveBundledBdjJreDirs(executablePath: linuxLibExe, hostOs: BlurayHostOs.linux),
        hostOs: BlurayHostOs.linux,
        includeSystemPaths: false,
      );
      final linuxLibJars = BlurayRuntimeManager.instance.discoverBdjJars(
        bundledSearchDirs: resolveBundledBdjJarDirs(executablePath: linuxLibExe, hostOs: BlurayHostOs.linux),
        hostOs: BlurayHostOs.linux,
        includeSystemPaths: false,
      );
      expect(linuxLibJres.length, 1);
      expect(linuxLibJres.first.isBundled, isTrue);
      expect(linuxLibJars?.isBundled, isTrue);

      // 4. Android ARM64 layout: <filesDir>/bdj/jre (JDK 8 aarch64) & <filesDir>/j2re-image (JDK 17/21 lib/server/libjvm.so)
      final androidFiles = '${root.path}${sep}android_files';
      writeJre(
        '$androidFiles${sep}bdj${sep}jre',
        const ['lib', 'aarch64', 'server', 'libjvm.so'],
        '1.8.0_402',
      );
      writeJre(
        '$androidFiles${sep}j2re-image',
        const ['lib', 'server', 'libjvm.so'],
        '21.0.7',
      );
      writeJars('$androidFiles${sep}bluray_runtime${sep}bdj');

      final androidJres = BlurayRuntimeManager.instance.discoverJavaCandidates(
        bundledRoots: resolveBundledBdjJreDirs(
          executablePath: '',
          hostOs: BlurayHostOs.android,
          androidAppFilesDir: androidFiles,
        ),
        hostOs: BlurayHostOs.android,
        includeSystemPaths: false,
      );
      final androidJars = BlurayRuntimeManager.instance.discoverBdjJars(
        bundledSearchDirs: resolveBundledBdjJarDirs(
          executablePath: '',
          hostOs: BlurayHostOs.android,
          androidAppFilesDir: androidFiles,
        ),
        hostOs: BlurayHostOs.android,
        includeSystemPaths: false,
      );
      expect(androidJres.length, 2);
      final (bestAndroid, _) = selectBestBdjJavaCandidate(androidJres);
      expect(bestAndroid?.isBundled, isTrue);
      expect(bestAndroid?.majorVersion, 21);
      expect(androidJars?.isBundled, isTrue);
    });

    test('selectBestBdjJavaCandidate prefers custom > bundled > downloaded > system for equal LTS rank', () {
      const system21 = JavaRuntimeCandidate(
        javaHome: '/usr/lib/jvm/java-21',
        jvmLibraryPath: '/usr/lib/jvm/java-21/lib/server/libjvm.so',
        versionString: '21.0.6',
        majorVersion: 21,
        source: 'system',
      );
      const downloaded21 = JavaRuntimeCandidate(
        javaHome: '/appSupport/jre',
        jvmLibraryPath: '/appSupport/jre/lib/server/libjvm.so',
        versionString: '21.0.7',
        majorVersion: 21,
        source: 'downloaded',
      );
      const bundled21 = JavaRuntimeCandidate(
        javaHome: '/app/bdj/jre',
        jvmLibraryPath: '/app/bdj/jre/lib/server/libjvm.so',
        versionString: '21.0.7',
        majorVersion: 21,
        source: 'bundled',
      );
      const custom17 = JavaRuntimeCandidate(
        javaHome: '/custom/jre17',
        jvmLibraryPath: '/custom/jre17/lib/server/libjvm.so',
        versionString: '17.0.12',
        majorVersion: 17,
        source: 'custom',
      );

      expect(selectBestBdjJavaCandidate([system21, downloaded21, bundled21]).$1, bundled21);
      expect(selectBestBdjJavaCandidate([system21, downloaded21]).$1, downloaded21);
      expect(selectBestBdjJavaCandidate([bundled21, custom17]).$1, custom17);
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

    testWidgets('BlurayMenuSettingsCard surfaces Built-in JRE 21 (zero-setup) in zh and en', (
      tester,
    ) async {
      const bundledStatus = BlurayRuntimeStatus(
        hasLibbluray: true,
        libmpvPath: r'C:\app\libmpv-2.dll',
        javaReadiness: BlurayJavaReadiness.ready,
        activeJava: JavaRuntimeCandidate(
          javaHome: r'C:\app\bdj\jre',
          jvmLibraryPath: r'C:\app\bdj\jre\bin\server\jvm.dll',
          versionString: '21.0.7',
          majorVersion: 21,
          source: 'bundled',
        ),
        bdjJars: BdjJarBundle(
          j2seJarPath: r'C:\app\bdj\libbluray-j2se-1.5.1.jar',
          awtJarPath: r'C:\app\bdj\libbluray-awt-j2se-1.5.1.jar',
          version: '1.5.1',
          source: 'bundled',
        ),
        hostOs: BlurayHostOs.windows,
      );
      expect(bundledStatus.hasBundledJre, isTrue);
      expect(bundledStatus.hasBundledBdjRuntime, isTrue);
      expect(bundledStatus.canPlayBdjMenu, isTrue);

      await tester.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(
            child: BlurayMenuSettingsCard(statusOverride: bundledStatus),
          ),
          locale: const Locale('zh'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('内置极简 JRE 21 (免配置)'), findsWidgets);
      expect(find.textContaining('内置 BD-J JAR 1.5.1 + AWT'), findsOneWidget);

      await tester.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(
            child: BlurayMenuSettingsCard(statusOverride: bundledStatus),
          ),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Built-in JRE 21'), findsWidgets);
      expect(find.textContaining('Built-in BD-J JAR 1.5.1 + AWT'), findsOneWidget);
    });

    testWidgets('BlurayMenuSettingsCard shows honest Android pending & ready status without desktop installer button', (
      tester,
    ) async {
      const androidPending = BlurayRuntimeStatus(
        hasLibbluray: false,
        libmpvPath: null,
        javaReadiness: BlurayJavaReadiness.missing,
        hostOs: BlurayHostOs.android,
      );
      expect(androidPending.isAndroid, isTrue);
      expect(androidPending.supportsDesktopBdjInstall, isFalse);

      await tester.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(
            child: BlurayMenuSettingsCard(statusOverride: androidPending),
          ),
          locale: const Locale('zh'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_bluray_install_bdj_btn')), findsNothing);
      expect(find.byKey(const Key('settings_bluray_android_pending_notice')), findsOneWidget);
      expect(find.byKey(const Key('settings_bluray_pick_java_btn')), findsOneWidget);

      const androidReady = BlurayRuntimeStatus(
        hasLibbluray: true,
        libmpvPath: '/data/app/lib/arm64/libmpv.so',
        javaReadiness: BlurayJavaReadiness.ready,
        activeJava: JavaRuntimeCandidate(
          javaHome: '/data/user/0/dev.fira.player/files/bdj/jre',
          jvmLibraryPath: '/data/user/0/dev.fira.player/files/bdj/jre/lib/aarch64/server/libjvm.so',
          versionString: '21.0.7',
          majorVersion: 21,
          source: 'bundled',
        ),
        bdjJars: BdjJarBundle(
          j2seJarPath: '/data/user/0/dev.fira.player/files/bdj/libbluray-j2se-1.5.1.jar',
          awtJarPath: '/data/user/0/dev.fira.player/files/bdj/libbluray-awt-j2se-1.5.1.jar',
          version: '1.5.1',
          source: 'bundled',
        ),
        hostOs: BlurayHostOs.android,
      );
      expect(androidReady.canPlayBdjMenu, isTrue);

      await tester.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(
            child: BlurayMenuSettingsCard(statusOverride: androidReady),
          ),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_bluray_install_bdj_btn')), findsNothing);
      expect(find.byKey(const Key('settings_bluray_android_ready_notice')), findsOneWidget);
    });

    testWidgets('PosterCard supports keyboard/TV Enter activation and MediaDetailPage shows BLU-RAY BDMV badge', (
      tester,
    ) async {
      var activated = false;
      const bdmvMovie = FiraMediaItem(
        id: 77,
        uid: 'bdmv:akira',
        kind: 'movie',
        title: 'Akira 4K Remaster',
        year: 1988,
        rating: 8.4,
        durationMs: 7440000,
        resolutionBadge: '4K',
        hdrBadge: 'HDR10',
        videoCodec: 'hevc',
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );

      await tester.pumpWidget(
        _wrapApp(
          SizedBox(
            width: 180,
            height: 300,
            child: PosterCard(
              item: bdmvMovie,
              onTap: () => activated = true,
            ),
          ),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();

      // Move keyboard focus onto PosterCard and activate with Enter.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(activated, isTrue);

      // MediaDetailPage surfaces BLU-RAY BDMV badge for optical disc items.
      await tester.pumpWidget(
        _wrapApp(
          const MediaDetailPage(
            initialItem: bdmvMovie,
            initialDetail: FiraMediaDetail(
              summary: bdmvMovie,
              container: 'bdmv',
              fileSize: 64000000000,
            ),
          ),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('BLU-RAY BDMV'), findsOneWidget);
    });

    testWidgets('LibraryPage shows Clear Filters empty state when filters exclude all items', (
      tester,
    ) async {
      const sdMovie = FiraMediaItem(
        id: 1,
        uid: 'movie:sd',
        kind: 'movie',
        title: 'Classic 1080p Film',
        year: 1999,
        durationMs: 6000000,
        resolutionBadge: '1080p',
        positionMs: 0,
        isWatched: true,
        isFavorite: false,
        childCount: 0,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryMediaProvider(null).overrideWith((_) async => const [sdMovie]),
            enrichCandidatesProvider.overrideWith((_) async => const []),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: Scaffold(body: LibraryPage(onOpenSources: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Classic 1080p Film'), findsWidgets);

      await tester.tap(find.text('4K UHD'));
      await tester.pumpAndSettle();
      final clearBtn = find.byKey(const Key('library_clear_filters_btn'));
      expect(clearBtn, findsOneWidget);

      await tester.ensureVisible(clearBtn);
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      expect(find.text('Classic 1080p Film'), findsWidgets);
    });
  });
}
