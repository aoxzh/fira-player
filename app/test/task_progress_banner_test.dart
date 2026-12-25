import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/task_progress_provider.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_task_progress_banner.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

bool _fontsLoadedForCapture = false;

Future<void> _ensureCaptureFonts() async {
  if (_fontsLoadedForCapture) return;
  _fontsLoadedForCapture = true;
  final outDir = Platform.environment['FIRA_CAPTURE_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  try {
    final segoe = File(r'C:\Windows\Fonts\segoeui.ttf');
    final segoeBold = File(r'C:\Windows\Fonts\segoeuib.ttf');
    if (segoe.existsSync()) {
      for (final family in const [
        'Roboto',
        'Segoe UI Variable Text',
        'Segoe UI',
      ]) {
        final loader = FontLoader(family);
        loader.addFont(Future.value(ByteData.sublistView(segoe.readAsBytesSync())));
        if (segoeBold.existsSync()) {
          loader.addFont(
            Future.value(ByteData.sublistView(segoeBold.readAsBytesSync())),
          );
        }
        await loader.load();
      }
    }
    final flutterRoot =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    final matIcons = File(
      '$flutterRoot${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}MaterialIcons-Regular.otf',
    );
    final altIcons = File(
      '$flutterRoot${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}MaterialIcons-Regular.otf',
    );
    final resolvedIcons = matIcons.existsSync() ? matIcons : altIcons;
    if (resolvedIcons.existsSync()) {
      final iconLoader = FontLoader('MaterialIcons');
      iconLoader.addFont(
        Future.value(ByteData.sublistView(resolvedIcons.readAsBytesSync())),
      );
      await iconLoader.load();
    }
  } catch (_) {}
}

Future<void> _captureShot(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  final outDir = Platform.environment['FIRA_CAPTURE_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) return;
    final dir = Directory(outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await File(
      '${dir.path}${Platform.pathSeparator}$filename',
    ).writeAsBytes(byteData.buffer.asUint8List(), flush: true);
  });
}

class _FakeProgressCore extends FiraCoreService {
  _FakeProgressCore({
    this.sources = const [],
    this.isNativeReady = false,
  });

  final List<FiraSource> sources;
  final bool isNativeReady;
  Completer<(int, int)>? scanGate;
  int scanCalls = 0;

  @override
  bool get nativeAvailable => isNativeReady;

  @override
  Future<String?> getSetting(String key) async => null;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<FiraNetworkStatus> networkStatus() async => const FiraNetworkStatus(
    isAway: false,
    manualAway: false,
    homeSsids: '',
  );

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async => const [];

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 20}) async =>
      const [];

  @override
  Future<(int, int)> scanSource(
    int sourceId, {
    bool probeHeaders = true,
  }) async {
    scanCalls++;
    if (scanGate != null) {
      return scanGate!.future;
    }
    return (12, 3);
  }
}

Widget _wrapTestApp(
  Widget child, {
  required ProviderContainer container,
  ThemeData? theme,
  Locale locale = const Locale('en'),
}) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    locale: locale,
    theme: theme ?? firaDarkTheme(),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    home: child,
  ),
);

void main() {
  testWidgets(
    'FiraTaskProgressBanner renders indeterminate discovering, determinate scan, and metadata progress',
    (tester) async {
      final core = _FakeProgressCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: Stack(children: [FiraTaskProgressOverlay()]),
          ),
          container: container,
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('fira_task_progress_banner')), findsNothing);

      final notifier = container.read(firaTaskProgressProvider.notifier);

      // 1. Indeterminate scan discovery (total == null)
      notifier.startScan(sourceId: 1, sourceName: 'NAS Movies');
      await tester.pump();
      expect(find.byKey(const Key('fira_task_progress_banner')), findsOneWidget);
      expect(find.textContaining('Scanning "NAS Movies"'), findsOneWidget);
      final indBar = tester.widget<LinearProgressIndicator>(
        find.byKey(const Key('task_progress_scan_bar')),
      );
      expect(indBar.value, isNull);

      // 2. Determinate scan update: 42 / 180 (23%)
      notifier.updateScan(
        sourceId: 1,
        sourceName: 'NAS Movies',
        phase: 'probing',
        done: 42,
        total: 180,
        currentLabel: 'Dune.Part.Two.2024.2160p.HDR.mkv',
      );
      await tester.pumpAndSettle();
      expect(find.text('Scanning "NAS Movies" · 42 / 180 (23%)'), findsOneWidget);
      expect(find.text('Dune.Part.Two.2024.2160p.HDR.mkv'), findsOneWidget);
      final detBar = tester.widget<LinearProgressIndicator>(
        find.byKey(const Key('task_progress_scan_bar')),
      );
      expect(detBar.value, closeTo(42 / 180, 0.01));

      // 3. Simultaneous Metadata Scraping progress: 18 / 65 (28%)
      notifier.startEnrich(total: 65, currentTitle: 'Interstellar (2014)');
      notifier.updateEnrich(
        done: 18,
        total: 65,
        currentTitle: 'Interstellar (2014)',
        matched: 16,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('task_progress_scan_section')), findsOneWidget);
      expect(
        find.byKey(const Key('task_progress_enrich_section')),
        findsOneWidget,
      );
      expect(find.text('Scraping Metadata · 18 / 65 (28%)'), findsOneWidget);
      expect(find.text('Interstellar (2014)'), findsOneWidget);

      // 4. Collapse into sleek pill and expand back
      await tester.tap(find.byKey(const Key('task_progress_toggle_collapse_btn')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('task_progress_collapsed_pill')), findsOneWidget);
      expect(find.text('Scan 23% · Metadata 28%'), findsOneWidget);

      await tester.tap(find.byKey(const Key('task_progress_toggle_collapse_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fira_task_progress_banner')), findsOneWidget);

      // 5. Dismiss button hides banner cleanly
      await tester.tap(find.byKey(const Key('task_progress_dismiss_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fira_task_progress_banner')), findsNothing);
    },
  );

  testWidgets(
    'FiraTaskProgressBanner shows completion summary and auto-hides cleanly',
    (tester) async {
      final core = _FakeProgressCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: Stack(children: [FiraTaskProgressOverlay()]),
          ),
          container: container,
        ),
      );

      final notifier = container.read(firaTaskProgressProvider.notifier);
      notifier.startScan(sourceId: 1, sourceName: 'NAS Movies', total: 15);
      await tester.pump();

      notifier.finishScan(
        sourceId: 1,
        sourceName: 'NAS Movies',
        done: 15,
        total: 15,
        added: 12,
        updated: 3,
        autoHideAfter: const Duration(milliseconds: 250),
      );
      await tester.pump();
      expect(find.text('Completed · NAS Movies'), findsOneWidget);
      expect(find.text('Completed: +12 added, 3 updated'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('fira_task_progress_banner')), findsNothing);
    },
  );

  testWidgets(
    'FiraTaskProgressBanner localizes cleanly in Simplified Chinese',
    (tester) async {
      final core = _FakeProgressCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(firaTaskProgressProvider.notifier);
      notifier.updateScan(
        sourceId: 1,
        sourceName: 'NAS Movies',
        done: 42,
        total: 180,
        currentLabel: '流浪地球2.2023.mkv',
      );
      notifier.updateEnrich(
        done: 18,
        total: 65,
        currentTitle: '星际穿越 (2014)',
      );

      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: Stack(children: [FiraTaskProgressOverlay()]),
          ),
          container: container,
          locale: const Locale('zh'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('正在扫描「NAS Movies」 · 42 / 180 (23%)'), findsOneWidget);
      expect(find.text('正在刮削元数据 · 18 / 65 (28%)'), findsOneWidget);
      expect(find.text('星际穿越 (2014)'), findsOneWidget);
    },
  );

  testWidgets(
    'FiraAppShell overlays dual progress banner above mobile floating nav bar with zero overflow at 360x780',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final core = _FakeProgressCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          const FiraAppShell(),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      final notifier = container.read(firaTaskProgressProvider.notifier);
      notifier.updateScan(
        sourceId: 1,
        sourceName: 'Living Room Synology NAS Movies',
        done: 42,
        total: 180,
        currentLabel: 'Dune.Part.Two.2024.2160p.DV.HDR10.Atmos.mkv',
      );
      notifier.updateEnrich(
        done: 18,
        total: 65,
        currentTitle: 'Blade Runner 2049 (2017)',
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fira_task_progress_banner')), findsOneWidget);
      expect(find.byKey(const Key('task_progress_scan_section')), findsOneWidget);
      expect(
        find.byKey(const Key('task_progress_enrich_section')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SourcesPage displays live inline progress bar and counter on actively scanning source card',
    (tester) async {
      await _ensureCaptureFonts();
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final scanGate = Completer<(int, int)>();
      final core = _FakeProgressCore(
        isNativeReady: true,
        sources: const [
          FiraSource(
            id: 1,
            kind: 'smb',
            name: 'NAS Movies',
            addresses: ['smb://192.168.1.10/movies'],
            rootPath: '/movies',
            enabled: true,
          ),
          FiraSource(
            id: 2,
            kind: 'local',
            name: 'Local SSD',
            addresses: ['/media/ssd'],
            rootPath: '',
            enabled: true,
          ),
        ],
      )..scanGate = scanGate;

      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      final shotKey = GlobalKey();
      await tester.pumpWidget(
        _wrapTestApp(
          RepaintBoundary(
            key: shotKey,
            child: const Scaffold(body: SourcesPage()),
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('source_inline_progress_1')), findsNothing);

      // Click Scan on NAS Movies (id=1) -> inline progress activates immediately
      await tester.tap(find.byKey(const Key('source_scan_1')));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('source_inline_progress_1')), findsOneWidget);
      expect(find.byKey(const Key('source_inline_progress_2')), findsNothing);

      // Push live Rust snapshot update -> inline counter & bar update determinately
      container.read(firaTaskProgressProvider.notifier).applyScanSnapshotJson({
        'active': true,
        'finished': false,
        'source_id': 1,
        'source_name': 'NAS Movies',
        'phase': 'probing',
        'done': 42,
        'total': 180,
        'current_label': 'Arrival.2016.2160p.HDR.mkv',
        'added': 30,
        'updated': 12,
        'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
      });
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('42 / 180 (23%)'), findsOneWidget);
      expect(find.text('Arrival.2016.2160p.HDR.mkv'), findsOneWidget);
      await _captureShot(
        tester,
        shotKey,
        'sources_page_inline_scan_progress.png',
      );

      // Finish scan -> inline progress hides cleanly
      scanGate.complete((12, 3));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('source_inline_progress_1')), findsNothing);
      expect(core.scanCalls, 1);
    },
  );

  testWidgets(
    'FiraTaskProgressBanner renders dual progress cleanly in Dark and Light themes',
    (tester) async {
      await _ensureCaptureFonts();
      tester.view.physicalSize = const Size(520, 280);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const dualState = FiraTaskProgressState(
        scan: FiraScanTaskProgress(
          active: true,
          sourceId: 1,
          sourceName: 'NAS Movies',
          phase: 'probing',
          done: 42,
          total: 180,
          currentLabel: 'Dune.Part.Two.2024.2160p.DV.HDR10.mkv',
        ),
        enrich: FiraEnrichTaskProgress(
          active: true,
          done: 18,
          total: 65,
          currentTitle: 'Interstellar (2014)',
          matched: 16,
        ),
      );

      final darkKey = GlobalKey();
      final core = _FakeProgressCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          RepaintBoundary(
            key: darkKey,
            child: Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: SizedBox(
                    width: 420,
                    child: FiraTaskProgressBanner(
                      state: dualState,
                      onToggleCollapse: () {},
                      onDismiss: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
          container: container,
          theme: firaDarkTheme(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Scanning "NAS Movies" · 42 / 180 (23%)'), findsOneWidget);
      expect(find.text('Scraping Metadata · 18 / 65 (28%)'), findsOneWidget);
      await _captureShot(tester, darkKey, 'task_progress_banner_dark.png');

      final lightKey = GlobalKey();
      await tester.pumpWidget(
        _wrapTestApp(
          RepaintBoundary(
            key: lightKey,
            child: Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: SizedBox(
                    width: 420,
                    child: FiraTaskProgressBanner(
                      state: dualState,
                      onToggleCollapse: () {},
                      onDismiss: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
          container: container,
          theme: firaLightTheme(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Scanning "NAS Movies" · 42 / 180 (23%)'), findsOneWidget);
      expect(find.text('Scraping Metadata · 18 / 65 (28%)'), findsOneWidget);
      await _captureShot(tester, lightKey, 'task_progress_banner_light.png');
    },
  );

  test(
    'FiraCoreService progress reader is safe when native bridge is unloaded and ignores stale snapshots',
    () async {
      final core = _FakeProgressCore();
      expect(await core.readProgressSnapshotJson(kFiraProgressScanKey), isNull);

      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(firaTaskProgressProvider.notifier);
      notifier.startScan(sourceId: 7, sourceName: 'Fresh Scan');

      // Stale snapshot from 10 seconds ago must be ignored
      notifier.applyScanSnapshotJson({
        'active': false,
        'finished': true,
        'source_id': 7,
        'source_name': 'Old Scan',
        'done': 99,
        'total': 99,
        'updated_at_ms': DateTime.now().millisecondsSinceEpoch - 10000,
      });
      expect(container.read(firaTaskProgressProvider).scan.active, isTrue);
      expect(container.read(firaTaskProgressProvider).scan.done, 0);
    },
  );
}
