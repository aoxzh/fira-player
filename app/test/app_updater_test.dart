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

class _FakeAndroidInstaller extends AndroidApkInstaller {
  _FakeAndroidInstaller({this.canInstall = true});

  bool canInstall;
  bool openedSettings = false;
  String? installedApkPath;

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<bool> openInstallPermissionSettings() async {
    openedSettings = true;
    return true;
  }

  @override
  Future<bool> installApk(String path) async {
    installedApkPath = path;
    return true;
  }
}

void main() {
  group('SemVer & GitHub Releases Parsing', () {
    test('compareSemVer handles v0.2.0-beta.5 pre-release ordering accurately', () {
      expect(kFiraAppVersion, '0.2.0-beta.5');
      expect(
        kFiraReleasesApiUrl,
        'https://api.github.com/repos/aoxzh/fira-player/releases?per_page=10',
      );
      expect(compareSemVer('0.1.0-beta.1', '0.1.0-alpha.1'), greaterThan(0));
      expect(compareSemVer('v0.1.0-beta.2', '0.1.0-beta.1'), greaterThan(0));
      expect(compareSemVer('0.1.0', '0.1.0-beta.1'), greaterThan(0));
      expect(compareSemVer('v0.2.0-beta.1', '0.1.0-beta.1'), greaterThan(0));
      expect(compareSemVer('v0.1.0-beta.1+2', '0.1.0-beta.1'), 0);
    });

    test('parseReleasesPayload extracts Android arm64 APK, desktop archives, and SHA256SUMS.txt', () {
      final payload = jsonEncode([
        {
          'tag_name': 'v0.2.0-beta.1',
          'html_url': 'https://github.com/aoxzh/fira-player/releases/tag/v0.2.0-beta.1',
          'body': '## Highlights\n- In-app APK updater\n- Kazumi rule engine',
          'prerelease': true,
          'draft': false,
          'assets': [
            {
              'name': 'fira-player-0.2.0-beta.1-android-arm64.apk',
              'size': 42000000,
              'browser_download_url':
                  'https://github.com/aoxzh/fira-player/releases/download/v0.2.0-beta.1/fira-player-0.2.0-beta.1-android-arm64.apk',
            },
            {
              'name': 'fira-player-0.2.0-beta.1-windows-x64.zip',
              'size': 55000000,
              'browser_download_url':
                  'https://github.com/aoxzh/fira-player/releases/download/v0.2.0-beta.1/fira-player-0.2.0-beta.1-windows-x64.zip',
            },
            {
              'name': 'fira-player-0.2.0-beta.1-macos-arm64.tar.gz',
              'size': 51000000,
              'browser_download_url':
                  'https://github.com/aoxzh/fira-player/releases/download/v0.2.0-beta.1/fira-player-0.2.0-beta.1-macos-arm64.tar.gz',
            },
            {
              'name': 'fira-player-0.2.0-beta.1-linux-x64.tar.gz',
              'size': 49000000,
              'browser_download_url':
                  'https://github.com/aoxzh/fira-player/releases/download/v0.2.0-beta.1/fira-player-0.2.0-beta.1-linux-x64.tar.gz',
            },
            {
              'name': 'SHA256SUMS.txt',
              'size': 512,
              'browser_download_url':
                  'https://github.com/aoxzh/fira-player/releases/download/v0.2.0-beta.1/SHA256SUMS.txt',
            },
          ],
        },
        {
          'tag_name': 'v9.9.9',
          'draft': true,
          'prerelease': false,
          'assets': const [],
        },
      ]);

      final result = parseReleasesPayload(payload, currentVersion: '0.1.0-beta.1');
      expect(result, isA<AppUpdateAvailable>());
      final info = (result as AppUpdateAvailable).info;
      expect(info.version, 'v0.2.0-beta.1');
      expect(info.isPrerelease, isTrue);
      expect(info.apkAssetName, 'fira-player-0.2.0-beta.1-android-arm64.apk');
      expect(info.apkSizeBytes, 42000000);
      expect(info.apkDownloadUrl, endsWith('-android-arm64.apk'));
      expect(info.windowsZipUrl, endsWith('-windows-x64.zip'));
      expect(info.macosArchiveUrl, endsWith('-macos-arm64.tar.gz'));
      expect(info.linuxArchiveUrl, endsWith('-linux-x64.tar.gz'));
      expect(info.sha256SumsUrl, endsWith('SHA256SUMS.txt'));
      expect(info.preferredDownloadUrlForPlatform('android'), info.apkDownloadUrl);
      expect(info.preferredDownloadUrlForPlatform('windows'), info.windowsZipUrl);

      final upToDate = parseReleasesPayload(payload, currentVersion: '0.2.0');
      expect(upToDate, isA<AppUpdateUpToDate>());
    });
  });

  group('SHA-256 Verification, Atomic Download & Skip Persistence', () {
    test('pure-Dart SHA-256 matches standard NIST test vectors and parses SHA256SUMS.txt', () {
      expect(
        computeSha256Hex(const []),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        computeSha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );

      const sums = '''
ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  fira-player-0.2.0-beta.1-android-arm64.apk
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 *./fira-player-0.2.0-beta.1-windows-x64.zip
''';
      expect(
        lookupSha256ForAsset(sums, 'fira-player-0.2.0-beta.1-android-arm64.apk'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        lookupSha256ForAsset(sums, 'fira-player-0.2.0-beta.1-windows-x64.zip'),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test('downloadAndVerifyUpdateAsset verifies SHA-256 pass/fail against local HTTP server', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payloadBytes = utf8.encode('synthetic-fira-apk-binary-payload-v0.2.0');
        final validSha = computeSha256Hex(payloadBytes);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((req) {
          req.response.headers.contentLength = payloadBytes.length;
          req.response.add(payloadBytes);
          req.response.close();
        });

        final tempDir = await Directory.systemTemp.createTemp('fira_updater_dl_');
        addTearDown(() => tempDir.delete(recursive: true));

        final goodPath = '${tempDir.path}${Platform.pathSeparator}good.apk';
        var lastReceived = 0;
        final ok = await downloadAndVerifyUpdateAsset(
          url: 'http://127.0.0.1:${server.port}/good.apk',
          destPath: goodPath,
          expectedSha256: validSha,
          onProgress: (r, _) => lastReceived = r,
        );
        expect(ok.verified, isTrue);
        expect(ok.sha256Hex, validSha);
        expect(lastReceived, payloadBytes.length);
        expect(File(goodPath).existsSync(), isTrue);
        expect(File('$goodPath.part').existsSync(), isFalse);

        // Mismatched SHA-256 must fail and clean up .part without creating dest file
        final badPath = '${tempDir.path}${Platform.pathSeparator}bad.apk';
        await expectLater(
          downloadAndVerifyUpdateAsset(
            url: 'http://127.0.0.1:${server.port}/bad.apk',
            destPath: badPath,
            expectedSha256: '0' * 64,
          ),
          throwsA(isA<UpdateVerificationException>()),
        );
        expect(File(badPath).existsSync(), isFalse);
        expect(File('$badPath.part').existsSync(), isFalse);
      }, _PassthroughHttpOverrides());
    });

    test('UpdatePreferencesStore persists skipped version', () async {
      final tempDir = await Directory.systemTemp.createTemp('fira_updater_pref_');
      addTearDown(() => tempDir.delete(recursive: true));
      final store = UpdatePreferencesStore(overrideDir: tempDir);

      expect(await store.isVersionSkipped('v0.2.0-beta.1'), isFalse);
      await store.setSkippedVersion('v0.2.0-beta.1');
      expect(await store.isVersionSkipped('0.2.0-beta.1'), isTrue);
      expect(await store.isVersionSkipped('0.3.0'), isFalse);
    });
  });

  group('AppUpdateDialog Widget', () {
    const sampleInfo = AppUpdateInfo(
      version: 'v0.2.0-beta.1',
      releaseUrl: 'https://github.com/aoxzh/fira-player/releases/tag/v0.2.0-beta.1',
      notes: '- Added in-app APK updater\n- Improved Kazumi compatibility',
      isPrerelease: true,
      apkDownloadUrl:
          'https://github.com/aoxzh/fira-player/releases/download/v0.2.0-beta.1/fira-player-0.2.0-beta.1-android-arm64.apk',
      apkAssetName: 'fira-player-0.2.0-beta.1-android-arm64.apk',
      apkSizeBytes: 41943040,
      windowsZipUrl:
          'https://github.com/aoxzh/fira-player/releases/download/v0.2.0-beta.1/fira-player-0.2.0-beta.1-windows-x64.zip',
      sha256SumsUrl:
          'https://github.com/aoxzh/fira-player/releases/download/v0.2.0-beta.1/SHA256SUMS.txt',
    );

    testWidgets('Android flow downloads, verifies SHA-256, and invokes installer', (
      tester,
    ) async {
      final installer = _FakeAndroidInstaller(canInstall: true);
      String? verifiedExpectedSha;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: AppUpdateDialog(
              info: sampleInfo,
              isAndroidOverride: true,
              installer: installer,
              textFetcher: (_) async =>
                  '${'a' * 64}  fira-player-0.2.0-beta.1-android-arm64.apk\n',
              resolveDestPath: (name) async => '/cache/updates/$name',
              downloader: ({
                required url,
                required destPath,
                expectedSha256,
                onProgress,
              }) async {
                verifiedExpectedSha = expectedSha256;
                onProgress?.call(20971520, 41943040);
                onProgress?.call(41943040, 41943040);
                return DownloadedUpdateFile(
                  filePath: destPath,
                  bytesWritten: 41943040,
                  sha256Hex: 'a' * 64,
                  verified: true,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pre-release'), findsOneWidget);
      expect(find.text('40.0 MB'), findsOneWidget);
      expect(find.text('SHA-256'), findsOneWidget);
      expect(find.text('Download & Install APK'), findsOneWidget);

      await tester.tap(find.text('Download & Install APK'));
      await tester.pumpAndSettle();

      expect(verifiedExpectedSha, 'a' * 64);
      expect(
        installer.installedApkPath,
        '/cache/updates/fira-player-0.2.0-beta.1-android-arm64.apk',
      );
    });

    testWidgets('Android flow prompts install permission when disallowed', (
      tester,
    ) async {
      final installer = _FakeAndroidInstaller(canInstall: false);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: AppUpdateDialog(
              info: sampleInfo,
              isAndroidOverride: true,
              installer: installer,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Download & Install APK'));
      await tester.pumpAndSettle();

      expect(installer.openedSettings, isTrue);
      expect(installer.installedApkPath, isNull);
      expect(
        find.textContaining('Allow installing apps from this source'),
        findsOneWidget,
      );
    });

    testWidgets(
      'Desktop read-only install falls back to GitHub download URL cleanly',
      (tester) async {
        String? openedUrl;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: AppUpdateDialog(
                info: sampleInfo,
                isAndroidOverride: false,
                operatingSystemOverride: 'windows',
                desktopCapabilityOverride: const SelfUpdateCapability(
                  supported: false,
                  mode: DesktopInstallMode.windowsPortable,
                  unsupportedReason:
                      SelfUpdateUnsupportedReason.installDirNotWritable,
                ),
                openUrl: (url) async {
                  openedUrl = url;
                  return true;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Download on GitHub'), findsOneWidget);
        expect(find.textContaining('read-only'), findsOneWidget);
        await tester.tap(find.text('Download on GitHub'));
        await tester.pumpAndSettle();
        expect(openedUrl, isNotNull);
      },
    );
  });
}
