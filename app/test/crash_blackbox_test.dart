import 'dart:io';

import 'package:fira_player/src/bridge/app_diagnostic_log.dart';
import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/settings/crash_blackbox.dart';
import 'package:fira_player/src/features/settings/crash_diagnostics_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StubLanPushCore extends FiraCoreService {
  final List<(String, String)> calls = <(String, String)>[];

  @override
  Future<void> setSetting(String key, String value) async {
    calls.add((key, value));
  }

  @override
  Future<String?> getSetting(String key) async {
    if (key == '__fira_cmd_result__:lan_push:start') {
      return '{"url":"http://192.168.1.9:51234/diagnostics?token=abcDEF0123456789abcDEF0123456789","expires_at_ms":9999999999999,"port":51234,"mode":"diagnostics","allow_iptv":false}';
    }
    return null;
  }
}

Widget _wrap(Widget child, {FiraCoreService? core}) {
  return ProviderScope(
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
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
  group('CrashBlackboxSanitizer', () {
    test('redacts URLs, credentials, headers, tokens, IPs, emails, and paths', () {
      final winHomeSample = ['C:', 'Users', 'ExampleUser'].join(r'\');
      final macHomeSample = ['', 'Users', 'ExampleUser'].join('/');
      final sample =
          'GET https://alice:superpass@nas.example.com:8096/Items/1?api_key=deadbeef1234 '
          'Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjMifQ.sigxyz12 '
          'tmdb_key=9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d '
          'peer=192.168.1.42 v6=fe80::1ff:fe23:4567:890a mapped=::ffff:192.168.1.9 '
          'user=alice@example.com '
          r'win='
          '$winHomeSample'
          r'\Videos\clip.mkv '
          'mac=$macHomeSample/Movies/clip.mkv '
          'android=/storage/emulated/0/Download/clip.mkv '
          'at=2026-12-28T16:07:44.123Z mod=fira_core::lan_push';

      final clean = CrashBlackboxSanitizer.sanitize(sample);
      expect(clean, isNot(contains('superpass')));
      expect(clean, isNot(contains('nas.example.com')));
      expect(clean, isNot(contains('deadbeef1234')));
      expect(clean, isNot(contains('eyJhbGciOi')));
      expect(clean, isNot(contains('9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d')));
      expect(clean, isNot(contains('192.168.1.42')));
      expect(clean, isNot(contains('fe80::1ff:fe23:4567:890a')));
      expect(clean, isNot(contains('::ffff:192.168.1.9')));
      expect(clean, isNot(contains('alice@example.com')));
      expect(clean, isNot(contains(winHomeSample)));
      expect(clean, isNot(contains(macHomeSample)));
      expect(clean, isNot(contains('/storage/emulated/0')));
      expect(clean, contains('[USER_PATH]'));
      // Timestamps and Rust module paths remain readable.
      expect(clean, contains('2026-12-28T16:07:44.123Z'));
      expect(clean, contains('fira_core::lan_push'));
    });

    test('redacts SFTP/WebDAV/WS/RTMPS/file/fira URLs, forward-slash Windows paths, and multi-cookie headers', () {
      final winForwardHome = ['C:', 'Users', 'Alice'].join('/');
      final sample =
          'sftp://alice:s3cr3t@nas.local:22/media/movie.mkv '
          'dav://bob:pw@webdav.local/share davs://bob:pw@webdav.local/secure '
          'rtmps://live.example.com/app/stream_key_999 '
          'ws://127.0.0.1:8080/sync?token=abc wss://sync.example.com/room/1 '
          'file:///$winForwardHome/Videos/clip.mkv '
          'fira://rule/import?payload=secret123 '
          'path=$winForwardHome/Downloads/movie.mkv\n'
          'Cookie: theme=dark; PHPSESSID=super_secret_session_999; csrf=tok_456\n'
          'Set-Cookie: sid=another_secret_777; Path=/; HttpOnly; Secure\n'
          'Host: clean-line';

      final clean = CrashBlackboxSanitizer.sanitize(sample);
      expect(clean, isNot(contains('s3cr3t')));
      expect(clean, isNot(contains('nas.local')));
      expect(clean, isNot(contains('webdav.local')));
      expect(clean, isNot(contains('stream_key_999')));
      expect(clean, isNot(contains('sync.example.com')));
      expect(clean, isNot(contains('secret123')));
      expect(clean, isNot(contains('Alice')));
      expect(clean, isNot(contains('super_secret_session_999')));
      expect(clean, isNot(contains('tok_456')));
      expect(clean, isNot(contains('another_secret_777')));
      expect(clean, contains('sftp://[REDACTED]'));
      expect(clean, contains('dav://[REDACTED]'));
      expect(clean, contains('davs://[REDACTED]'));
      expect(clean, contains('rtmps://[REDACTED]'));
      expect(clean, contains('ws://[REDACTED]'));
      expect(clean, contains('wss://[REDACTED]'));
      expect(clean, contains('file://[REDACTED]'));
      expect(clean, contains('fira://[REDACTED]'));
      expect(clean, contains('path=[USER_PATH]/Downloads/movie.mkv'));
      expect(clean, contains('Host: clean-line'));
    });
  });

  group('CrashBlackbox lifecycle & persistence', () {
    late Directory tempDir;
    late CrashBlackbox box;
    late bool clearedNative;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('fira_blackbox_test_');
      clearedNative = false;
      const channel = MethodChannel(CrashBlackbox.methodChannelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getExitHistory') {
              return [
                {
                  'reason': 'LOW_MEMORY',
                  'reasonCode': 3,
                  'status': 0,
                  'importance': 100,
                  'pssKb': 512000,
                  'rssKb': 768000,
                  'timestampMs': 1700000000000,
                  'description': 'lmk kill from 10.0.0.5',
                  'processName': 'dev.fira.fira_player',
                },
              ];
            }
            if (call.method == 'getNativeCrashLog') {
              return 'Exception: failed https://secret:pw@host/v1';
            }
            if (call.method == 'clearNativeCrashLog') {
              clearedNative = true;
              return true;
            }
            return null;
          });
      box = CrashBlackbox();
      box.setDirectoryOverride(tempDir);
    });

    tearDown(() async {
      const channel = MethodChannel(CrashBlackbox.methodChannelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('dirty-exit flag detects abnormal exit and clears on clean shutdown', () async {
      final first = await box.beginSession(appVersion: '0.4.3');
      expect(first, CrashExitStatus.normal);
      final flag = File(
        '${tempDir.path}${Platform.pathSeparator}${CrashBlackbox.dirtyFlagFileName}',
      );
      expect(flag.existsSync(), isTrue);

      // Simulate hard crash (restart without endSessionCleanly).
      final afterCrash = CrashBlackbox();
      afterCrash.setDirectoryOverride(tempDir);
      final second = await afterCrash.beginSession(appVersion: '0.4.3');
      expect(second, CrashExitStatus.abnormal);

      // Clean exit deletes flag so next boot is normal.
      await afterCrash.endSessionCleanly();
      expect(flag.existsSync(), isFalse);
      final afterClean = CrashBlackbox();
      afterClean.setDirectoryOverride(tempDir);
      final third = await afterClean.beginSession(appVersion: '0.4.3');
      expect(third, CrashExitStatus.normal);
    });

    test('rolling breadcrumbs cap at 40 sanitized entries and persist snapshot', () async {
      await box.beginSession(appVersion: '0.4.3');
      for (var i = 0; i < 55; i++) {
        await box.recordBreadcrumb('play', 'step=$i url=https://u:p@10.0.0.1/$i');
      }
      expect(box.breadcrumbs.length, CrashBlackbox.maxBreadcrumbs);
      expect(box.breadcrumbs.first.message, contains('step=15'));
      expect(box.breadcrumbs.last.message, contains('step=54'));
      expect(box.breadcrumbs.last.message, isNot(contains('10.0.0.1')));

      await box.recordRenderSnapshot(
        const MpvRenderSnapshot(
          vo: 'gpu-next',
          hwdec: 'mediacodec-copy',
          hwdecCurrent: 'mediacodec-copy',
          pixelFormat: 'p010',
          videoCodec: 'hevc',
          width: 3840,
          height: 2160,
          fps: 23.976,
          hdrActive: true,
          doviProfile: 5,
          renderWarnings: ['probe failed on http://192.168.1.2/test.mkv'],
        ),
      );

      final report = await box.collectReport();
      final md = box.buildMarkdownReport(report, appVersion: '0.4.3', proxyPort: 49152);
      expect(md, contains('LOW_MEMORY'));
      expect(md, contains('500.0'));
      expect(md, contains('gpu-next'));
      expect(md, isNot(contains('10.0.0.5')));
      expect(md, isNot(contains('192.168.1.2')));
      expect(md, isNot(contains('secret:pw')));

      await box.clearAllLogs();
      expect(clearedNative, isTrue);
      expect(box.breadcrumbs, isEmpty);
      expect(box.lastRenderSnapshot, isNull);
    });

    test('clearAllLogs removes/truncates fira-core.log and fira-core.log.1', () async {
      await box.beginSession(appVersion: '0.5.0');
      final coreLog = File(
        '${tempDir.path}${Platform.pathSeparator}${AppDiagnosticLog.coreLogFileName}',
      );
      final coreLog1 = File(
        '${tempDir.path}${Platform.pathSeparator}${AppDiagnosticLog.coreLogFileName}.1',
      );
      final appLog = File(
        '${tempDir.path}${Platform.pathSeparator}${AppDiagnosticLog.appLogFileName}',
      );
      await coreLog.writeAsString('2026-12-28 rust core log line\n');
      await coreLog1.writeAsString('2026-12-27 rotated core log\n');
      await appLog.writeAsString('2026-12-28 app log line\n');

      final before = await box.collectReport(includeNativeChannel: false);
      expect(before.combinedLogTail, contains('rust core log line'));

      await box.clearAllLogs();
      expect(coreLog.existsSync() ? coreLog.readAsStringSync() : '', isEmpty);
      expect(coreLog1.existsSync() ? coreLog1.readAsStringSync() : '', isEmpty);
      expect(appLog.existsSync() ? appLog.readAsStringSync() : '', isEmpty);

      final after = await box.collectReport(includeNativeChannel: false);
      expect(after.combinedLogTail, isEmpty);
    });

    test('onAppPaused disarms dirty flag and onAppResumed re-arms it', () async {
      await box.beginSession(appVersion: '0.5.0');
      final flag = File(
        '${tempDir.path}${Platform.pathSeparator}${CrashBlackbox.dirtyFlagFileName}',
      );
      expect(flag.existsSync(), isTrue);
      expect(box.isFlagArmed, isTrue);

      // App goes to background (`paused`) -> dirty flag is cleared immediately.
      await box.onAppPaused();
      expect(flag.existsSync(), isFalse);
      expect(box.isFlagArmed, isFalse);

      // Process killed in background without `detached` -> next boot is NORMAL.
      final afterBackgroundKill = CrashBlackbox();
      afterBackgroundKill.setDirectoryOverride(tempDir);
      expect(
        await afterBackgroundKill.beginSession(appVersion: '0.5.0'),
        CrashExitStatus.normal,
      );

      // Resuming from pause re-arms the flag so a foreground crash is still caught.
      await afterBackgroundKill.onAppPaused();
      expect(flag.existsSync(), isFalse);
      await afterBackgroundKill.onAppResumed();
      expect(flag.existsSync(), isTrue);
      expect(afterBackgroundKill.isFlagArmed, isTrue);

      final afterForegroundCrash = CrashBlackbox();
      afterForegroundCrash.setDirectoryOverride(tempDir);
      expect(
        await afterForegroundCrash.beginSession(appVersion: '0.5.0'),
        CrashExitStatus.abnormal,
      );
    });

    test('reconciles dirty flag against Android API 30+ ApplicationExitInfo USER_REQUESTED/USER_STOPPED', () async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final startedIso = DateTime.fromMillisecondsSinceEpoch(
        nowMs - 5000,
        isUtc: true,
      ).toIso8601String();

      expect(
        CrashBlackbox.reconcileExitStatusWithAndroidHistory(
          dirtyFlagStatus: CrashExitStatus.abnormal,
          previousSessionStartedAtIso: startedIso,
          exitHistory: [
            AndroidExitRecord(
              reason: 'USER_REQUESTED',
              reasonCode: 10,
              status: 0,
              importance: 100,
              pssKb: 100,
              rssKb: 200,
              timestampMs: nowMs,
            ),
          ],
        ),
        CrashExitStatus.normal,
      );

      expect(
        CrashBlackbox.reconcileExitStatusWithAndroidHistory(
          dirtyFlagStatus: CrashExitStatus.abnormal,
          previousSessionStartedAtIso: startedIso,
          exitHistory: [
            AndroidExitRecord(
              reason: 'USER_STOPPED',
              reasonCode: 11,
              status: 0,
              importance: 100,
              pssKb: 100,
              rssKb: 200,
              timestampMs: nowMs,
            ),
          ],
        ),
        CrashExitStatus.normal,
      );

      // Genuine CRASH_NATIVE or LOW_MEMORY stays abnormal.
      expect(
        CrashBlackbox.reconcileExitStatusWithAndroidHistory(
          dirtyFlagStatus: CrashExitStatus.abnormal,
          previousSessionStartedAtIso: startedIso,
          exitHistory: [
            AndroidExitRecord(
              reason: 'CRASH_NATIVE',
              reasonCode: 5,
              status: 11,
              importance: 100,
              pssKb: 100,
              rssKb: 200,
              timestampMs: nowMs,
            ),
          ],
        ),
        CrashExitStatus.abnormal,
      );

      // Stale USER_REQUESTED predating previous session does NOT exonerate a newer dirty flag.
      expect(
        CrashBlackbox.reconcileExitStatusWithAndroidHistory(
          dirtyFlagStatus: CrashExitStatus.abnormal,
          previousSessionStartedAtIso: startedIso,
          exitHistory: [
            AndroidExitRecord(
              reason: 'USER_REQUESTED',
              reasonCode: 10,
              status: 0,
              importance: 100,
              pssKb: 100,
              rssKb: 200,
              timestampMs: nowMs - 300000,
            ),
          ],
        ),
        CrashExitStatus.abnormal,
      );
    });

    test('AppDiagnosticLog.getLogDir does not permanently cache pre-Rust fallback dir', () async {
      final fallbackRoot = await Directory.systemTemp.createTemp('fira_fallback_');
      final rustLogsDir = await Directory.systemTemp.createTemp('fira_rust_logs_');
      var rustReady = false;
      var rustCalls = 0;

      AppDiagnosticLog.instance.setLogDirResolversForTest(
        rustLogDirProvider: () async {
          rustCalls++;
          if (!rustReady) throw StateError('Rust not initialized yet');
          return rustLogsDir.path;
        },
        fallbackSupportDirProvider: () async => fallbackRoot,
      );
      addTearDown(() async {
        AppDiagnosticLog.instance.setLogDirResolversForTest();
        if (fallbackRoot.existsSync()) await fallbackRoot.delete(recursive: true);
        if (rustLogsDir.existsSync()) await rustLogsDir.delete(recursive: true);
      });

      // Before Rust init: returns fallback dir, does NOT cache it.
      final first = await AppDiagnosticLog.instance.getLogDir();
      expect(first?.path, '${fallbackRoot.path}${Platform.pathSeparator}logs');
      expect(AppDiagnosticLog.instance.cachedLogDirForTest, isNull);
      expect(rustCalls, 1);

      // Once Rust initializes: resolves and permanently caches Rust log dir.
      rustReady = true;
      final second = await AppDiagnosticLog.instance.getLogDir();
      expect(second?.path, rustLogsDir.path);
      expect(AppDiagnosticLog.instance.cachedLogDirForTest?.path, rustLogsDir.path);
      expect(rustCalls, 2);

      // Subsequent calls return cached Rust log dir without re-invoking Rust.
      final third = await AppDiagnosticLog.instance.getLogDir();
      expect(third?.path, rustLogsDir.path);
      expect(rustCalls, 2);
    });

    testWidgets('CrashDiagnosticsSheet shows abnormal badge, exit info, and QR export', (tester) async {
      final core = _StubLanPushCore();
      const report = CrashBlackboxReportData(
        exitStatus: CrashExitStatus.abnormal,
        previousSessionStartedAtIso: '2026-12-28T06:00:00Z',
        breadcrumbs: [
          CrashBreadcrumb(
            timestampIso: '2026-12-28T06:01:00Z',
            category: 'player',
            message: 'opened item',
          ),
        ],
        exitHistory: [
          AndroidExitRecord(
            reason: 'LOW_MEMORY',
            reasonCode: 3,
            status: 0,
            importance: 100,
            pssKb: 600 * 1024,
            rssKb: 820 * 1024,
            timestampMs: 1700000000000,
          ),
        ],
        lastRenderSnapshot: MpvRenderSnapshot(
          vo: 'gpu',
          hwdec: 'no',
          pixelFormat: 'yuv420p',
          width: 1920,
          height: 1080,
        ),
      );

      await tester.pumpWidget(
        _wrap(
          CrashDiagnosticsSheet(
            proxyPort: 49152,
            initialReport: report,
            blackbox: box,
            core: core,
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('about_diagnostics_dialog')), findsOneWidget);
      expect(find.byKey(const Key('crash_status_abnormal_badge')), findsOneWidget);
      expect(find.byKey(const Key('crash_exit_history_section')), findsOneWidget);
      expect(find.byKey(const Key('crash_render_snapshot_section')), findsOneWidget);
      expect(find.text('PROXY 127.0.0.1:49152'), findsOneWidget);

      await tester.tap(find.byKey(const Key('crash_blackbox_qr_export_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lan_push_qr_dialog')), findsOneWidget);
      expect(find.byKey(const Key('lan_push_qr_code')), findsOneWidget);

      await tester.tap(find.byKey(const Key('lan_push_close_btn')));
      await tester.pumpAndSettle();
      expect(
        core.calls.any((c) => c.$1 == '__fira_cmd__:lan_push:stop'),
        isTrue,
      );
    });
  });
}
