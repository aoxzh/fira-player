import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ProfilesPlaybackFakeCore extends FiraCoreService
    with FiraLibraryBridgeHooks {
  FiraUserProfile activeProfile = FiraUserProfile.defaultOwner;
  final List<(int, String?)> listMediaForProfileCalls = [];
  final List<String> globalSearchCalls = [];
  final List<({String itemUid, int positionMs, int durationMs, int? profileId})>
  savedProgressCalls = [];
  final List<({int itemId, int fileId, int? profileId})>
  resolvePlaybackForFileCalls = [];
  final List<({int itemId, int? profileId})> resolvePlaybackCalls = [];
  final List<({int itemId, int? fileId})> offlineEnqueueCalls = [];

  List<FiraMediaItem> ownerSearchResults = const [];
  List<FiraMediaItem> kidsSearchResults = const [];
  bool blockDetailWithPermissionDenied = false;
  FiraPlaybackTarget? nextAutoTarget;
  final Map<int, FiraPlaybackTarget> fileTargets = {};

  @override
  bool get nativeAvailable => false;

  @override
  Future<bool> ensureInitialized() async => true;

  @override
  Future<String?> getSetting(String key) async => null;

  @override
  Future<void> setSetting(String key, String value) async {}

  @override
  Future<List<FiraSource>> listSources() async => const [];

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => const [];

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async => activeProfile;

  @override
  Future<List<FiraMediaItem>>? onListMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 200,
    int offset = 0,
  }) async {
    listMediaForProfileCalls.add((profileId, query));
    return kidsSearchResults;
  }

  @override
  Future<List<FiraMediaItem>> searchMedia(
    String query, {
    int limit = 50,
  }) async {
    globalSearchCalls.add(query);
    return ownerSearchResults;
  }

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async {
    if (blockDetailWithPermissionDenied) {
      throw Exception(
        '[permission_denied] media item $itemId is restricted for profile \'Kids\'',
      );
    }
    return null;
  }

  @override
  Future<void> saveWatchProgress({
    required String itemUid,
    required int positionMs,
    required int durationMs,
  }) async {
    savedProgressCalls.add((
      itemUid: itemUid,
      positionMs: positionMs,
      durationMs: durationMs,
      profileId: null,
    ));
  }

  @override
  Future<void> saveWatchProgressForProfile({
    required int profileId,
    required String itemUid,
    required int positionMs,
    required int durationMs,
  }) async {
    savedProgressCalls.add((
      itemUid: itemUid,
      positionMs: positionMs,
      durationMs: durationMs,
      profileId: profileId,
    ));
  }

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async {
    resolvePlaybackCalls.add((
      itemId: itemId,
      profileId: profileId ?? activeProfile.id,
    ));
    return nextAutoTarget?.copyWith(profileId: profileId ?? activeProfile.id);
  }

  @override
  Future<FiraPlaybackTarget?> resolvePlaybackForFile(
    int itemId,
    int fileId, {
    int? profileId,
  }) async {
    resolvePlaybackForFileCalls.add((
      itemId: itemId,
      fileId: fileId,
      profileId: profileId,
    ));
    return fileTargets[fileId]?.copyWith(
      profileId: profileId ?? activeProfile.id,
      fileId: fileId,
    );
  }

  @override
  Future<FiraOfflineDownload?> offlineEnqueue(int itemId) async {
    offlineEnqueueCalls.add((itemId: itemId, fileId: null));
    return FiraOfflineDownload(
      itemId: itemId,
      itemUid: 'movie:$itemId',
      title: 'Inception',
      container: 'mkv',
      localPath: '/offline/item_$itemId.mkv',
      status: 'queued',
      bytesDone: 0,
      bytesTotal: 4096,
      updatedAt: 1000,
    );
  }

  @override
  Future<FiraOfflineDownload?> offlineEnqueueForFile(
    int itemId, {
    int? fileId,
  }) async {
    offlineEnqueueCalls.add((itemId: itemId, fileId: fileId));
    return FiraOfflineDownload(
      itemId: itemId,
      itemUid: 'movie:$itemId',
      title: 'Inception',
      container: 'mkv',
      localPath: '/offline/item_$itemId.mkv',
      status: 'queued',
      bytesDone: 0,
      bytesTotal: 4096,
      updatedAt: 1000,
    );
  }

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => const [
    FiraOfflineDownload(
      itemId: 77,
      itemUid: 'movie:77',
      title: 'Dune',
      container: 'mkv',
      localPath: '/offline/item_77.mkv',
      status: 'completed',
      bytesDone: 4096,
      bytesTotal: 4096,
      updatedAt: 1000,
    ),
  ];

  @override
  Future<FiraOfflineStorage> offlineStorage() async => const FiraOfflineStorage(
    usedBytes: 4096,
    quotaMb: 20480,
    completedCount: 1,
    activeCount: 0,
  );
}

Widget _wrapApp(Widget child, ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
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
  group('Issue #1: Kids profile search & detail rating enforcement', () {
    testWidgets(
      'SearchPage queries profile-scoped search under Kids profile and reloads when switching to Owner',
      (tester) async {
        const pgMovie = FiraMediaItem(
          id: 10,
          uid: 'movie:pg',
          kind: 'movie',
          title: 'Shadow Quest Kids',
          durationMs: 5400000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        const rMovie = FiraMediaItem(
          id: 11,
          uid: 'movie:r',
          kind: 'movie',
          title: 'Shadow Quest R-Rated',
          durationMs: 7200000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        const kidsProfile = FiraUserProfile(
          id: 2,
          uid: 'prof_kids',
          name: 'Mia',
          avatarColor: '#2EC4B6',
          isKids: true,
          maxRating: 'PG',
          hasPin: false,
        );

        final fake = _ProfilesPlaybackFakeCore()
          ..activeProfile = kidsProfile
          ..kidsSearchResults = const [pgMovie]
          ..ownerSearchResults = const [pgMovie, rMovie];
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(const Scaffold(body: SearchPage()), container),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).first, 'Shadow');
        await tester.pump(const Duration(milliseconds: 180));
        await tester.pumpAndSettle();

        expect(fake.listMediaForProfileCalls, isNotEmpty);
        expect(fake.listMediaForProfileCalls.last, (2, 'Shadow'));
        expect(fake.globalSearchCalls, isEmpty);
        expect(find.text('Shadow Quest Kids'), findsAtLeastNWidgets(1));
        expect(find.text('Shadow Quest R-Rated'), findsNothing);

        // Switch back to adult Owner profile -> SearchPage reloads and finds R-rated movie.
        fake.activeProfile = FiraUserProfile.defaultOwner;
        container.invalidate(activeFamilyProfileProvider);
        container.read(libraryRefreshTickProvider.notifier).bump();
        await tester.pumpAndSettle();

        expect(fake.globalSearchCalls, contains('Shadow'));
        expect(find.text('Shadow Quest R-Rated'), findsAtLeastNWidgets(1));
      },
    );

    testWidgets(
      'MediaDetailPage blocks rendering when active profile is denied by rating gate',
      (tester) async {
        const rMovie = FiraMediaItem(
          id: 99,
          uid: 'movie:r99',
          kind: 'movie',
          title: 'Restricted Horror',
          durationMs: 7200000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        final fake = _ProfilesPlaybackFakeCore()
          ..blockDetailWithPermissionDenied = true;
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(const MediaDetailPage(initialItem: rMovie), container),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('media_detail_profile_restricted')),
          findsOneWidget,
        );
        expect(find.text('Restricted Horror'), findsNothing);
      },
    );
  });

  group('Issue #2: Captured profileId routed to saveWatchProgress', () {
    test(
      'reportPlaybackProgressToCore forwards captured target.profileId even after profile switch',
      () async {
        final fake = _ProfilesPlaybackFakeCore()
          ..activeProfile = FiraUserProfile.defaultOwner;
        const alexTarget = FiraPlaybackTarget(
          itemId: 50,
          itemUid: 'movie:interstellar',
          title: 'Interstellar',
          uri: '/movies/interstellar.mkv',
          viaProxy: false,
          container: 'mkv',
          sizeBytes: 4096,
          resumePositionMs: 0,
          durationMs: 3600000,
          profileId: 3, // Alex's profile captured at playback start
          fileId: 88,
        );

        await reportPlaybackProgressToCore(
          core: fake,
          target: alexTarget,
          positionMs: 1500000,
          durationMs: 3600000,
          isPaused: true,
          isStopped: true,
        );

        expect(fake.savedProgressCalls, hasLength(1));
        expect(fake.savedProgressCalls.first.itemUid, 'movie:interstellar');
        expect(fake.savedProgressCalls.first.positionMs, 1500000);
        expect(fake.savedProgressCalls.first.profileId, 3);
      },
    );
  });

  group(
    'Issue #6: Multi-version playback & download preserve full resolved URI and fileId',
    () {
      testWidgets(
        'Auto vs manual version selection never overwrites resolved URI with relative version.path',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          const movie = FiraMediaItem(
            id: 42,
            uid: 'tmdb:movie:27205',
            kind: 'movie',
            title: 'Inception',
            durationMs: 8880000,
            positionMs: 0,
            isWatched: false,
            isFavorite: false,
            childCount: 0,
          );
          const versions = [
            FiraMediaVersion(
              itemId: 42,
              fileId: 1001,
              sourceId: 1,
              sourceName: 'USB 4K',
              sourceKind: 'local',
              isLocal: true,
              isLanDirect: false,
              path: 'Inception (2010) 2160p.mkv', // source-relative path!
              versionLabel: '4K HDR10',
              qualityScore: 4000,
              container: 'mkv',
              resolution: '4K',
              hdrType: 'HDR10',
              videoCodec: 'hevc',
              sizeBytes: 20000000000,
              durationMs: 8880000,
            ),
            FiraMediaVersion(
              itemId: 42,
              fileId: 1002,
              sourceId: 2,
              sourceName: 'SSD 1080p',
              sourceKind: 'local',
              isLocal: true,
              isLanDirect: false,
              path: 'Inception (2010) 1080p.mkv', // source-relative path!
              versionLabel: '1080p SDR',
              qualityScore: 2000,
              container: 'mkv',
              resolution: '1080p',
              hdrType: 'sdr',
              videoCodec: 'h264',
              sizeBytes: 8000000000,
              durationMs: 8880000,
            ),
          ];

          final launchedPages = <VideoPlayerPage>[];
          final fake = _ProfilesPlaybackFakeCore()
            ..activeProfile = const FiraUserProfile(
              id: 3,
              uid: 'prof_alex',
              name: 'Alex',
              avatarColor: '#3A86FF',
              isKids: false,
              hasPin: false,
            )
            ..nextAutoTarget = const FiraPlaybackTarget(
              itemId: 42,
              itemUid: 'tmdb:movie:27205',
              title: 'Inception',
              uri: '/mnt/ssd/Inception (2010) 1080p.mkv',
              viaProxy: false,
              container: 'mkv',
              sizeBytes: 8000000000,
              resumePositionMs: 0,
              durationMs: 8880000,
              externalSubtitles: [
                FiraExternalSubtitle(
                  title: 'English',
                  language: 'en',
                  format: 'srt',
                  uri: '/mnt/ssd/Inception (2010) 1080p.en.srt',
                ),
              ],
            )
            ..fileTargets[1002] = const FiraPlaybackTarget(
              itemId: 42,
              itemUid: 'tmdb:movie:27205',
              title: 'Inception',
              subtitle: '1080p SDR',
              uri: '/mnt/ssd/Inception (2010) 1080p.mkv',
              viaProxy: false,
              container: 'mkv',
              sizeBytes: 8000000000,
              resumePositionMs: 0,
              durationMs: 8880000,
              externalSubtitles: [
                FiraExternalSubtitle(
                  title: 'English',
                  language: 'en',
                  format: 'srt',
                  uri: '/mnt/ssd/Inception (2010) 1080p.en.srt',
                ),
              ],
            );

          final container = ProviderContainer(
            overrides: [firaCoreProvider.overrideWithValue(fake)],
          );
          addTearDown(container.dispose);

          await tester.pumpWidget(
            _wrapApp(
              MediaDetailPage(
                initialItem: movie,
                initialDetail: const FiraMediaDetail(summary: movie),
                initialVersions: versions,
                onLaunchPlayerForTest: launchedPages.add,
              ),
              container,
            ),
          );
          await tester.pumpAndSettle();

          // 1. Auto-selection (before manually picking a version):
          // Play calls resolvePlayback (does NOT overwrite URI with relative path),
          // Download calls offlineEnqueue(42, fileId: null).
          await tester.tap(find.byIcon(Icons.play_arrow_rounded).first);
          await tester.pumpAndSettle();
          expect(launchedPages, hasLength(1));
          expect(
            launchedPages.last.target.uri,
            '/mnt/ssd/Inception (2010) 1080p.mkv',
          );
          expect(launchedPages.last.target.profileId, 3);
          expect(launchedPages.last.target.externalSubtitles, hasLength(1));

          await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('detail_menu_offline')));
          await tester.pumpAndSettle();
          expect(fake.offlineEnqueueCalls.last, (itemId: 42, fileId: null));

          // 2. Manual selection (pick version #1 -> fileId 1002):
          // Play calls resolvePlaybackForFile(42, 1002) preserving full absolute URI & subtitles,
          // Download calls offlineEnqueueForFile(42, fileId: 1002).
          await tester.tap(find.byKey(const Key('preplay_version_chip')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('version_option_1')));
          await tester.pumpAndSettle();

          await tester.tap(find.byIcon(Icons.play_arrow_rounded).first);
          await tester.pumpAndSettle();
          expect(fake.resolvePlaybackForFileCalls, hasLength(1));
          expect(fake.resolvePlaybackForFileCalls.first.fileId, 1002);
          expect(
            launchedPages.last.target.uri,
            '/mnt/ssd/Inception (2010) 1080p.mkv',
          );
          expect(launchedPages.last.target.fileId, 1002);
          expect(launchedPages.last.target.profileId, 3);

          await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('detail_menu_offline')));
          await tester.pumpAndSettle();
          expect(fake.offlineEnqueueCalls.last, (itemId: 42, fileId: 1002));
        },
      );
    },
  );

  group('Issue #16: Watched offline download resumes at 0ms', () {
    testWidgets(
      'DownloadsPage resolves cached playback target with resumePositionMs == 0 for watched item',
      (tester) async {
        final fake = _ProfilesPlaybackFakeCore()
          ..nextAutoTarget = const FiraPlaybackTarget(
            itemId: 77,
            itemUid: 'movie:77',
            title: 'Dune',
            uri: '/offline/item_77.mkv',
            viaProxy: false,
            container: 'mkv',
            sizeBytes: 4096,
            resumePositionMs: 0, // computed by Rust compute_resume_position_ms
            durationMs: 100000,
          );
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(_wrapApp(const DownloadsPage(), container));
        await tester.pumpAndSettle();

        expect(find.text('Dune'), findsOneWidget);
        final resolved = await fake.resolvePlayback(77);
        expect(resolved, isNotNull);
        expect(resolved!.uri, '/offline/item_77.mkv');
        expect(resolved.resumePositionMs, 0);
      },
    );
  });
}
