import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/settings/app_update_dialog.dart';
import 'package:fira_player/src/features/settings/app_updater.dart';
import 'package:fira_player/src/features/settings/desktop_self_updater.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: child,
  );
}

class _PassthroughHttpOverrides extends HttpOverrides {}

void main() {
  group('Release Asset Parsing (Desktop + fira-node Isolation)', () {
    test('extracts Windows zip/setup.exe, Linux tar.gz/AppImage, macOS tar.gz/dmg and skips fira-node', () {
      final payload = jsonEncode([
        {
          'tag_name': 'v0.3.0',
          'html_url': 'https://github.com/aoxzh/fira-player/releases/tag/v0.3.0',
          'body': 'Desktop self-update support',
          'prerelease': false,
          'draft': false,
          'assets': [
            // fira-node assets intentionally listed FIRST to verify they never shadow fira-player
            {
              'name': 'fira-node-0.3.0-windows-x64.zip',
              'size': 8000000,
              'browser_download_url': 'https://example.invalid/fira-node-0.3.0-windows-x64.zip',
            },
            {
              'name': 'fira-node-0.3.0-linux-x64.tar.gz',
              'size': 7000000,
              'browser_download_url': 'https://example.invalid/fira-node-0.3.0-linux-x64.tar.gz',
            },
            {
              'name': 'fira-node-0.3.0-macos-arm64.tar.gz',
              'size': 7500000,
              'browser_download_url': 'https://example.invalid/fira-node-0.3.0-macos-arm64.tar.gz',
            },
            {
              'name': 'fira-player-0.3.0-windows-x64.zip',
              'size': 56000000,
              'browser_download_url': 'https://example.invalid/fira-player-0.3.0-windows-x64.zip',
            },
            {
              'name': 'fira-player-0.3.0-windows-x64-setup.exe',
              'size': 48000000,
              'browser_download_url': 'https://example.invalid/fira-player-0.3.0-windows-x64-setup.exe',
            },
            {
              'name': 'fira-player-0.3.0-linux-x64.tar.gz',
              'size': 50000000,
              'browser_download_url': 'https://example.invalid/fira-player-0.3.0-linux-x64.tar.gz',
            },
            {
              'name': 'fira-player-0.3.0-linux-x64.AppImage',
              'size': 52000000,
              'browser_download_url': 'https://example.invalid/fira-player-0.3.0-linux-x64.AppImage',
            },
            {
              'name': 'fira-player-0.3.0-macos-arm64.dmg',
              'size': 54000000,
              'browser_download_url': 'https://example.invalid/fira-player-0.3.0-macos-arm64.dmg',
            },
            {
              'name': 'fira-player-0.3.0-macos-arm64.tar.gz',
              'size': 53000000,
              'browser_download_url': 'https://example.invalid/fira-player-0.3.0-macos-arm64.tar.gz',
            },
            {
              'name': 'SHA256SUMS.txt',
              'size': 1024,
              'browser_download_url': 'https://example.invalid/SHA256SUMS.txt',
            },
          ],
        },
      ]);

      final res = parseReleasesPayload(payload, currentVersion: '0.2.0-beta.1');
      expect(res, isA<AppUpdateAvailable>());
      final info = (res as AppUpdateAvailable).info;

      expect(info.windowsZipName, 'fira-player-0.3.0-windows-x64.zip');
      expect(info.windowsZipSizeBytes, 56000000);
      expect(info.windowsInstallerUrl, endsWith('fira-player-0.3.0-windows-x64-setup.exe'));
      expect(info.linuxArchiveName, 'fira-player-0.3.0-linux-x64.tar.gz');
      expect(info.linuxAppImageName, 'fira-player-0.3.0-linux-x64.AppImage');
      expect(info.linuxAppImageSizeBytes, 52000000);
      expect(info.macosArchiveName, 'fira-player-0.3.0-macos-arm64.tar.gz');
      expect(info.macosDmgUrl, endsWith('fira-player-0.3.0-macos-arm64.dmg'));

      expect(info.preferredFallbackDownloadUrlForPlatform('windows'), info.windowsInstallerUrl);
      expect(info.preferredFallbackDownloadUrlForPlatform('macos'), info.macosDmgUrl);
      expect(info.preferredFallbackDownloadUrlForPlatform('linux'), info.linuxAppImageUrl);

      final winAsset = selectDesktopUpdateAsset(info, DesktopInstallMode.windowsPortable);
      final appImgAsset = selectDesktopUpdateAsset(info, DesktopInstallMode.linuxAppImage);
      final linuxTarAsset = selectDesktopUpdateAsset(info, DesktopInstallMode.linuxPortable);
      final macAsset = selectDesktopUpdateAsset(info, DesktopInstallMode.macosAppBundle);

      expect(winAsset?.name, 'fira-player-0.3.0-windows-x64.zip');
      expect(appImgAsset?.name, 'fira-player-0.3.0-linux-x64.AppImage');
      expect(linuxTarAsset?.name, 'fira-player-0.3.0-linux-x64.tar.gz');
      expect(macAsset?.name, 'fira-player-0.3.0-macos-arm64.tar.gz');
    });
  });

  group('Desktop Capability Detection & Payload Resolution', () {
    test('detects Windows writable vs read-only install directory', () {
      final writable = checkDesktopSelfUpdateCapability(
        operatingSystemOverride: 'windows',
        resolvedExecutableOverride: r'D:\Apps\FiraPlayer\fira_player.exe',
        writableProbeOverride: (_) => true,
      );
      expect(writable.supported, isTrue);
      expect(writable.mode, DesktopInstallMode.windowsPortable);
      expect(writable.executablePath, r'D:\Apps\FiraPlayer\fira_player.exe');

      final readOnly = checkDesktopSelfUpdateCapability(
        operatingSystemOverride: 'windows',
        resolvedExecutableOverride: r'C:\Program Files\Fira Player\fira_player.exe',
        writableProbeOverride: (_) => false,
      );
      expect(readOnly.supported, isFalse);
      expect(readOnly.unsupportedReason, SelfUpdateUnsupportedReason.installDirNotWritable);
    });

    test('detects Linux AppImage vs portable dir vs read-only system dir', () {
      final appImage = checkDesktopSelfUpdateCapability(
        operatingSystemOverride: 'linux',
        resolvedExecutableOverride: '/tmp/.mount_fira/usr/bin/fira_player',
        environmentOverride: const {'APPIMAGE': '/opt/apps/FiraPlayer.AppImage'},
        writableProbeOverride: (_) => true,
      );
      expect(appImage.supported, isTrue);
      expect(appImage.mode, DesktopInstallMode.linuxAppImage);
      expect(appImage.targetPath, '/opt/apps/FiraPlayer.AppImage');

      final roAppImage = checkDesktopSelfUpdateCapability(
        operatingSystemOverride: 'linux',
        resolvedExecutableOverride: '/tmp/.mount_fira/usr/bin/fira_player',
        environmentOverride: const {'APPIMAGE': '/opt/fira/FiraPlayer.AppImage'},
        writableProbeOverride: (_) => false,
      );
      expect(roAppImage.supported, isFalse);
      expect(roAppImage.unsupportedReason, SelfUpdateUnsupportedReason.installDirNotWritable);

      final portable = checkDesktopSelfUpdateCapability(
        operatingSystemOverride: 'linux',
        resolvedExecutableOverride: '/opt/apps/fira-player/fira_player',
        environmentOverride: const {},
        writableProbeOverride: (_) => true,
      );
      expect(portable.supported, isTrue);
      expect(portable.mode, DesktopInstallMode.linuxPortable);
    });

    test('detects macOS .app bundle, read-only /Volumes DMG, and AppTranslocation', () {
      expect(
        resolveMacOsAppBundle('/Applications/Fira Player.app/Contents/MacOS/fira_player'),
        '/Applications/Fira Player.app',
      );
      expect(resolveMacOsAppBundle('/usr/local/bin/fira_player'), isNull);

      final ok = checkDesktopSelfUpdateCapability(
        operatingSystemOverride: 'macos',
        resolvedExecutableOverride: '/Applications/Fira Player.app/Contents/MacOS/fira_player',
        writableProbeOverride: (_) => true,
      );
      expect(ok.supported, isTrue);
      expect(ok.mode, DesktopInstallMode.macosAppBundle);
      expect(ok.targetPath, '/Applications/Fira Player.app');

      final dmg = checkDesktopSelfUpdateCapability(
        operatingSystemOverride: 'macos',
        resolvedExecutableOverride: '/Volumes/Fira Player 0.2.0/Fira Player.app/Contents/MacOS/fira_player',
        writableProbeOverride: (_) => true,
      );
      expect(dmg.supported, isFalse);
      expect(dmg.unsupportedReason, SelfUpdateUnsupportedReason.macosReadOnlyVolume);

      final translocated = checkDesktopSelfUpdateCapability(
        operatingSystemOverride: 'macos',
        resolvedExecutableOverride: '/private/var/folders/xx/AppTranslocation/ABC/d/Fira Player.app/Contents/MacOS/fira_player',
        writableProbeOverride: (_) => true,
      );
      expect(translocated.supported, isFalse);
      expect(translocated.unsupportedReason, SelfUpdateUnsupportedReason.macosReadOnlyVolume);
    });

    test('resolveDesktopPayloadRoot unwraps Windows/Linux wrapper folder and locates macOS .app', () async {
      final temp = await Directory.systemTemp.createTemp('fira_payload_root_');
      addTearDown(() => temp.delete(recursive: true));

      final winRoot = Directory('${temp.path}${Platform.pathSeparator}win');
      final winInner = Directory('${winRoot.path}${Platform.pathSeparator}fira-player-0.3.0-windows-x64');
      await winInner.create(recursive: true);
      await File('${winInner.path}${Platform.pathSeparator}fira_player.exe').writeAsString('bin');
      expect(resolveDesktopPayloadRoot(winRoot, os: 'windows').path, winInner.path);

      final macRoot = Directory('${temp.path}${Platform.pathSeparator}mac');
      final macApp = Directory('${macRoot.path}${Platform.pathSeparator}Fira Player.app');
      await Directory('${macRoot.path}${Platform.pathSeparator}__MACOSX').create(recursive: true);
      await macApp.create(recursive: true);
      expect(resolveDesktopPayloadRoot(macRoot, os: 'macos').path, macApp.path);
    });
  });

  group('Detached Apply Script Generation & Injection Safety', () {
    test('Windows PowerShell script escapes single quotes and avoids shell interpolation', () {
      final script = buildWindowsApplyScript(
        waitPid: 4242,
        payloadDir: r"C:\Temp\fira's\$(calc)\payload",
        targetDir: r"C:\Apps\o'brien\Fira Player",
        executablePath: r"C:\Apps\o'brien\Fira Player\fira_player.exe",
        stagingDir: r"C:\Temp\fira's\stage",
      );

      expect(script, contains(r"$payload = 'C:\Temp\fira''s\$(calc)\payload'"));
      expect(script, contains(r"$target = 'C:\Apps\o''brien\Fira Player'"));
      expect(script, contains(r"$exe = 'C:\Apps\o''brien\Fira Player\fira_player.exe'"));
      expect(script, contains(r'$waitPid = 4242'));
      expect(script, contains('.fira-update-backup'));
      expect(script, contains(r'Start-Process -FilePath $exe -WorkingDirectory $target'));

      final cmd = windowsApplyHelperCommand(r'C:\Temp\apply.ps1');
      expect(cmd, containsAllInOrder(['/c', 'start', '', '/min', 'powershell', '-NoProfile']));
      expect(cmd.last, r'C:\Temp\apply.ps1');
    });

    test('Linux AppImage, Linux portable, and macOS scripts safely escape hostile shell metacharacters', () {
      const hostile = "/tmp/o'brien; rm -rf /; \$(id)";

      final appImg = buildLinuxAppImageApplyScript(
        waitPid: 1111,
        payloadAppImage: '$hostile/new.AppImage',
        targetAppImage: '$hostile/Fira.AppImage',
        stagingDir: '$hostile/stage',
      );
      expect(appImg, contains(r"o'\''brien; rm -rf /; $(id)"));
      expect(appImg, contains('chmod +x'));
      expect(appImg, contains('.fira-new'));
      expect(appImg, contains('.fira-old'));
      expect(appImg, contains('nohup'));

      final portable = buildLinuxPortableApplyScript(
        waitPid: 2222,
        payloadDir: '$hostile/payload',
        targetDir: '$hostile/install',
        executablePath: '$hostile/install/fira_player',
        stagingDir: '$hostile/stage',
      );
      expect(portable, contains(r"o'\''brien; rm -rf /; $(id)"));
      expect(portable, contains('cp -a'));
      expect(portable, contains('nohup'));

      final mac = buildMacOsApplyScript(
        waitPid: 3333,
        payloadApp: '$hostile/Fira Player.app',
        targetApp: '/Applications/Fira Player.app',
        stagingDir: '$hostile/stage',
      );
      expect(mac, contains(r"o'\''brien; rm -rf /; $(id)"));
      expect(mac, contains('com.apple.quarantine'));
      expect(mac, contains("open -n '/Applications/Fira Player.app'"));
    });

    test('Windows PowerShell apply script mirrors payload while preserving user data', () async {
      if (!Platform.isWindows) return;
      final temp = await Directory.systemTemp.createTemp('fira_ps_apply_');
      addTearDown(() => temp.delete(recursive: true));

      final target = Directory('${temp.path}\\install')..createSync();
      final payload = Directory('${temp.path}\\stage\\payload')..createSync(recursive: true);
      final stage = Directory('${temp.path}\\stage');
      final logFile = '${temp.path}\\update.log';

      File('${target.path}\\fira_player.exe').writeAsStringSync('old-exe');
      Directory('${target.path}\\data').createSync();
      File('${target.path}\\data\\app.so').writeAsStringSync('old-so');
      File('${target.path}\\user_library.db').writeAsStringSync('keep-user-data');

      File('${payload.path}\\fira_player.exe').writeAsStringSync('new-exe-v0.3.0');
      Directory('${payload.path}\\data').createSync();
      File('${payload.path}\\data\\app.so').writeAsStringSync('new-so-v0.3.0');

      final scriptFile = File('${temp.path}\\apply.ps1');
      scriptFile.writeAsStringSync(
        buildWindowsApplyScript(
          waitPid: 999999,
          payloadDir: payload.path,
          targetDir: target.path,
          executablePath: '${target.path}\\fira_player.exe',
          stagingDir: stage.path,
          maxCopyAttempts: 3,
          retryDelayMs: 50,
          relaunch: false,
          logFilePathOverride: logFile,
        ),
      );

      final res = await Process.run('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptFile.path,
      ]);
      expect(res.exitCode, 0, reason: 'stderr: ${res.stderr}');
      expect(File('${target.path}\\fira_player.exe').readAsStringSync(), 'new-exe-v0.3.0');
      expect(File('${target.path}\\data\\app.so').readAsStringSync(), 'new-so-v0.3.0');
      // User data not present in payload must remain untouched!
      expect(File('${target.path}\\user_library.db').readAsStringSync(), 'keep-user-data');
      expect(Directory('${target.path}\\.fira-update-backup').existsSync(), isFalse);
      expect(stage.existsSync(), isFalse);
    });
  });

  group('End-to-End Desktop Download, SHA-256 Verify & Stage', () {
    test('downloads, verifies SHA-256, and stages Windows & Linux AppImage updates', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payloadBytes = utf8.encode('synthetic-fira-desktop-archive-payload');
        final validSha = computeSha256Hex(payloadBytes);

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((req) {
          if (req.uri.path == '/SHA256SUMS.txt') {
            final sums =
                '$validSha  fira-player-0.3.0-windows-x64.zip\n'
                '$validSha  fira-player-0.3.0-linux-x64.AppImage\n';
            req.response.write(sums);
          } else {
            req.response.headers.contentLength = payloadBytes.length;
            req.response.add(payloadBytes);
          }
          req.response.close();
        });

        final baseUrl = 'http://127.0.0.1:${server.port}';
        final info = AppUpdateInfo(
          version: 'v0.3.0',
          releaseUrl: 'https://github.com/aoxzh/fira-player/releases/tag/v0.3.0',
          notes: 'New desktop release',
          isPrerelease: false,
          windowsZipUrl: '$baseUrl/fira-player-0.3.0-windows-x64.zip',
          windowsZipName: 'fira-player-0.3.0-windows-x64.zip',
          windowsZipSizeBytes: payloadBytes.length,
          linuxAppImageUrl: '$baseUrl/fira-player-0.3.0-linux-x64.AppImage',
          linuxAppImageName: 'fira-player-0.3.0-linux-x64.AppImage',
          linuxAppImageSizeBytes: payloadBytes.length,
          sha256SumsUrl: '$baseUrl/SHA256SUMS.txt',
        );

        final tempRoot = await Directory.systemTemp.createTemp('fira_stage_e2e_');
        addTearDown(() => tempRoot.delete(recursive: true));

        // 1. Windows portable staging with verified SHA-256
        final steps = <DesktopUpdateStep>[];
        final winStaged = await downloadAndStageDesktopUpdate(
          info,
          capability: const SelfUpdateCapability(
            supported: true,
            mode: DesktopInstallMode.windowsPortable,
            targetPath: r'D:\FiraPlayer',
            executablePath: r'D:\FiraPlayer\fira_player.exe',
          ),
          operatingSystemOverride: 'windows',
          stagingRootOverride: tempRoot,
          onProgress: (p) => steps.add(p.step),
          archiveExtractorOverride: (archive, extracted, os) async {
            final inner = Directory('${extracted.path}${Platform.pathSeparator}fira-player-0.3.0-windows-x64');
            await inner.create(recursive: true);
            await File('${inner.path}${Platform.pathSeparator}fira_player.exe').writeAsString('v0.3.0');
          },
        );
        expect(winStaged.verified, isTrue);
        expect(winStaged.payloadPath, endsWith('fira-player-0.3.0-windows-x64'));
        expect(steps, containsAll([
          DesktopUpdateStep.downloading,
          DesktopUpdateStep.verifying,
          DesktopUpdateStep.extracting,
        ]));

        // 2. Linux AppImage staging (no archive extraction step!)
        final linuxSteps = <DesktopUpdateStep>[];
        final appImgStaged = await downloadAndStageDesktopUpdate(
          info,
          capability: const SelfUpdateCapability(
            supported: true,
            mode: DesktopInstallMode.linuxAppImage,
            targetPath: '/opt/apps/FiraPlayer.AppImage',
            executablePath: '/opt/apps/FiraPlayer.AppImage',
          ),
          operatingSystemOverride: 'windows', // skip native chmod in cross-OS test
          stagingRootOverride: tempRoot,
          onProgress: (p) => linuxSteps.add(p.step),
        );
        expect(appImgStaged.verified, isTrue);
        expect(appImgStaged.payloadPath, endsWith('.AppImage'));
        expect(File(appImgStaged.payloadPath).existsSync(), isTrue);
        expect(linuxSteps, isNot(contains(DesktopUpdateStep.extracting)));

        // 3. Tampered SHA-256 must fail and remove staging directory
        await expectLater(
          downloadAndStageDesktopUpdate(
            info,
            capability: const SelfUpdateCapability(
              supported: true,
              mode: DesktopInstallMode.windowsPortable,
              targetPath: r'D:\FiraPlayer',
              executablePath: r'D:\FiraPlayer\fira_player.exe',
            ),
            operatingSystemOverride: 'windows',
            stagingRootOverride: tempRoot,
            textFetcher: (_) async => '${'f' * 64}  fira-player-0.3.0-windows-x64.zip\n',
          ),
          throwsA(isA<UpdateVerificationException>()),
        );
      }, _PassthroughHttpOverrides());
    });
  });

  group('AppUpdateDialog Desktop 1-Click Self-Update UI', () {
    const desktopInfo = AppUpdateInfo(
      version: 'v0.3.0',
      releaseUrl: 'https://github.com/aoxzh/fira-player/releases/tag/v0.3.0',
      notes: '- 1-click desktop self-update\n- Live progress & SHA-256 verification',
      isPrerelease: false,
      windowsZipUrl: 'https://example.invalid/fira-player-0.3.0-windows-x64.zip',
      windowsZipName: 'fira-player-0.3.0-windows-x64.zip',
      windowsZipSizeBytes: 52428800,
      windowsInstallerUrl: 'https://example.invalid/fira-player-0.3.0-windows-x64-setup.exe',
      sha256SumsUrl: 'https://example.invalid/SHA256SUMS.txt',
    );

    testWidgets('shows Download & Restart, streams progress, verifies, and applies update', (
      tester,
    ) async {
      final completer = Completer<StagedDesktopUpdate>();
      StagedDesktopUpdate? applied;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: AppUpdateDialog(
              info: desktopInfo,
              isAndroidOverride: false,
              operatingSystemOverride: 'windows',
              desktopCapabilityOverride: const SelfUpdateCapability(
                supported: true,
                mode: DesktopInstallMode.windowsPortable,
                targetPath: r'D:\FiraPlayer',
                executablePath: r'D:\FiraPlayer\fira_player.exe',
              ),
              desktopStager: (info, {required capability, onProgress, cancelToken}) {
                onProgress?.call(
                  const DesktopUpdateProgress(
                    step: DesktopUpdateStep.downloading,
                    receivedBytes: 26214400,
                    totalBytes: 52428800,
                    bytesPerSecond: 10485760,
                  ),
                );
                return completer.future;
              },
              desktopApplier: (staged, {onBeforeExit}) async {
                applied = staged;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('50.0 MB'), findsOneWidget);
      expect(find.text('SHA-256'), findsOneWidget);
      expect(find.text('Download & Restart'), findsOneWidget);

      await tester.tap(find.text('Download & Restart'));
      await tester.pump();

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.textContaining('25.0 MB / 50.0 MB'), findsOneWidget);
      expect(find.textContaining('10.0 MB/s'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      completer.complete(
        const StagedDesktopUpdate(
          version: 'v0.3.0',
          mode: DesktopInstallMode.windowsPortable,
          stagingDir: r'C:\Temp\fira-stage',
          payloadPath: r'C:\Temp\fira-stage\payload',
          targetPath: r'D:\FiraPlayer',
          executablePath: r'D:\FiraPlayer\fira_player.exe',
          operatingSystem: 'windows',
          verified: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(applied?.version, 'v0.3.0');
      expect(find.text('Applying update & restarting…'), findsOneWidget);
    });

    testWidgets('Chinese locale renders 立即更新并重启 and error retry + GitHub fallback', (
      tester,
    ) async {
      String? fallbackUrl;

      await tester.pumpWidget(
        _wrapApp(
          locale: const Locale('zh'),
          Scaffold(
            body: AppUpdateDialog(
              info: desktopInfo,
              isAndroidOverride: false,
              operatingSystemOverride: 'windows',
              desktopCapabilityOverride: const SelfUpdateCapability(
                supported: true,
                mode: DesktopInstallMode.windowsPortable,
                targetPath: r'D:\FiraPlayer',
                executablePath: r'D:\FiraPlayer\fira_player.exe',
              ),
              desktopStager: (info, {required capability, onProgress, cancelToken}) async {
                throw const UpdateVerificationException('SHA-256 mismatch');
              },
              openUrl: (url) async {
                fallbackUrl = url;
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('立即更新并重启'), findsOneWidget);
      await tester.tap(find.text('立即更新并重启'));
      await tester.pumpAndSettle();

      expect(find.textContaining('SHA-256 mismatch'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('前往 GitHub 下载'), findsOneWidget);

      await tester.tap(find.text('前往 GitHub 下载'));
      await tester.pumpAndSettle();
      expect(fallbackUrl, desktopInfo.windowsInstallerUrl);
    });
  });
}
