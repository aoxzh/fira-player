import 'dart:async';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/sources/network_source_dialog.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _InMemoryNasCore extends FiraCoreService {
  _InMemoryNasCore({this.failScanError});

  final String? failScanError;
  final List<FiraSource> sources = [];
  final List<FiraMediaItem> media = [];
  int _nextSourceId = 1;
  int scanCalls = 0;

  @override
  bool get nativeAvailable => true;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraSource>> listSources() async => List.of(sources);

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 20}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async {
    if (kind == null) return List.of(media);
    return media.where((m) => m.kind == kind).toList();
  }

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 50,
  }) async => const [];

  @override
  Future<FiraNetworkStatus> networkStatus() async => const FiraNetworkStatus(
    isAway: false,
    manualAway: false,
    homeSsids: '',
  );

  @override
  Future<String?> getSetting(String key) async => null;

  @override
  Future<void> setSetting(String key, String value) async {}

  @override
  Future<int?> addSource({
    required String kind,
    required String name,
    required String address,
    List<String> extraAddresses = const [],
    String rootPath = '',
    String? username,
    String? password,
    String? credentialRef,
    bool allowInsecureTls = false,
  }) async {
    final id = _nextSourceId++;
    sources.add(
      FiraSource(
        id: id,
        kind: kind,
        name: name,
        addresses: [address, ...extraAddresses],
        rootPath: rootPath,
        username: username,
        credentialRef: credentialRef,
        enabled: true,
      ),
    );
    return id;
  }

  @override
  Future<(int added, int updated)> scanSource(
    int sourceId, {
    bool probeHeaders = true,
  }) async {
    scanCalls++;
    if (failScanError != null) {
      final idx = sources.indexWhere((s) => s.id == sourceId);
      if (idx >= 0) {
        final s = sources[idx];
        sources[idx] = FiraSource(
          id: s.id,
          kind: s.kind,
          name: s.name,
          addresses: s.addresses,
          rootPath: s.rootPath,
          username: s.username,
          credentialRef: s.credentialRef,
          enabled: s.enabled,
          lastScanError: failScanError,
        );
      }
      throw StateError(failScanError!);
    }
    media.addAll(const [
      FiraMediaItem(
        id: 701,
        uid: 'nas:movie:inception',
        kind: 'movie',
        title: 'Inception (NAS)',
        year: 2010,
        durationMs: 8880000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ]);
    return (1, 0);
  }
}

Widget _wrapApp(Widget child, {FiraCoreService? core}) {
  return ProviderScope(
    overrides: [if (core != null) firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: child,
    ),
  );
}

void main() {
  group('P0 Startup Core-Init Race & Retry Safety', () {
    test(
      'concurrent ensureInitialized() callers all wait for the same init and observe nativeAvailable == true',
      () async {
        final gate = Completer<int>();
        var initCalls = 0;
        final service = FiraCoreService(
          nativeInitializer: () {
            initCalls++;
            return gate.future;
          },
        );

        // Simulate HomePage + LibraryPage + SourcesPage firing concurrently at startup
        final results = <bool>[];
        final futures = List.generate(5, (_) async {
          await service.ensureInitialized();
          results.add(service.nativeAvailable);
        });

        await Future<void>.delayed(Duration.zero);
        expect(initCalls, 1);
        expect(results, isEmpty, reason: 'No caller may return early before init finishes');

        gate.complete(18080);
        await Future.wait(futures);

        expect(initCalls, 1);
        expect(results, everyElement(isTrue));
        expect(service.proxyPort, 18080);
      },
    );

    test('failed init clears _initFuture so subsequent calls retry cleanly and addSource throws readable error', () async {
      var attempt = 0;
      final service = FiraCoreService(
        nativeInitializer: () async {
          attempt++;
          if (attempt == 1) throw StateError('SQLite temporarily locked');
          return 18081;
        },
      );

      await service.ensureInitialized();
      expect(service.nativeAvailable, isFalse);
      expect(service.initError, contains('SQLite temporarily locked'));

      // Second call retries instead of being permanently stuck failed
      await service.ensureInitialized();
      expect(attempt, 2);
      expect(service.nativeAvailable, isTrue);
      expect(service.initError, isNull);
      expect(service.proxyPort, 18081);

      // Permanently unavailable core throws FiraCoreUnavailableException on addSource instead of silent null
      final broken = FiraCoreService(
        nativeInitializer: () async => throw StateError('missing fira_bridge.dll'),
      );
      await expectLater(
        broken.addSource(kind: 'smb', name: 'NAS', address: 'smb://10.0.0.2/media'),
        throwsA(isA<FiraCoreUnavailableException>()),
      );
    });
  });

  group('NAS Host / UNC / URL Input Parsing', () {
    test('parseNetworkHostInput normalizes Windows UNC, pasted SMB URLs, and NFS exports', () {
      final unc = parseNetworkHostInput('smb', r'\\192.168.1.50\Movies\4K', '');
      expect(unc.base, 'smb://192.168.1.50');
      expect(unc.share, 'Movies');
      expect(unc.extraPath, '4K');

      final pasted = parseNetworkHostInput('smb', 'smb://nas.local/Media/Anime', '');
      expect(pasted.base, 'smb://nas.local');
      expect(pasted.share, 'Media');
      expect(pasted.extraPath, 'Anime');

      final hostAndShare = parseNetworkHostInput('smb', '192.168.1.50', '/Video/Shows');
      expect(hostAndShare.base, 'smb://192.168.1.50');
      expect(hostAndShare.share, 'Video');
      expect(hostAndShare.extraPath, 'Shows');

      final nfs = parseNetworkHostInput('nfs', '192.168.1.50:/volume1/movies', '');
      expect(nfs.base, 'nfs://192.168.1.50');
      expect(nfs.share, '/volume1/movies');
    });
  });

  group('NAS Add -> Scan -> HomePage & LibraryPage Live Refresh', () {
    testWidgets(
      'Adding and scanning a NAS source immediately populates HomePage and LibraryPage via refresh tick',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final core = _InMemoryNasCore();
        late WidgetRef capturedRef;

        await tester.pumpWidget(
          _wrapApp(
            Consumer(
              builder: (_, ref, _) {
                capturedRef = ref;
                return Scaffold(
                  body: Row(
                    children: [
                      Expanded(child: HomePage(onOpenSources: () {})),
                      Expanded(child: LibraryPage(onOpenSources: () {})),
                    ],
                  ),
                );
              },
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Inception (NAS)'), findsNothing);

        // Simulate NAS source added + scanned + refresh tick bumped
        final id = await core.addSource(
          kind: 'smb',
          name: 'LivingRoom NAS',
          address: 'smb://192.168.1.10/Movies',
        );
        expect(id, isNotNull);
        final (added, _) = await core.scanSource(id!);
        expect(added, 1);
        capturedRef.read(libraryRefreshTickProvider.notifier).bump();

        await tester.pumpAndSettle();

        // Both HomePage and LibraryPage immediately display the scanned NAS movie
        expect(find.text('Inception (NAS)'), findsAtLeastNWidgets(2));
      },
    );

    testWidgets('SourcesPage surfaces scan error clearly in SnackBar and source card', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final core = _InMemoryNasCore(failScanError: 'HTTP 401 Unauthorized');
      await core.addSource(
        kind: 'webdav',
        name: 'Broken WebDAV',
        address: 'http://192.168.1.20:5005/dav',
      );

      await tester.pumpWidget(
        _wrapApp(const Scaffold(body: SourcesPage()), core: core),
      );
      await tester.pumpAndSettle();

      expect(find.text('Broken WebDAV'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pumpAndSettle();

      expect(find.textContaining('HTTP 401 Unauthorized'), findsAtLeastNWidgets(1));
    });

    test('FiraDesktopScrollBehavior enables mouse dragging for desktop horizontal shelves', () {
      const behavior = FiraDesktopScrollBehavior();
      expect(behavior.dragDevices, contains(PointerDeviceKind.mouse));
      expect(behavior.dragDevices, contains(PointerDeviceKind.touch));
    });
  });
}
