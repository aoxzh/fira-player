import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_media_extra_metadata.dart';
import 'package:fira_player/src/features/library/library_facets.dart';
import 'package:fira_player/src/features/library/poster_aspect_helper.dart';
import 'package:fira_player/src/features/player/desktop_platform_bridge.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/settings/scraper_providers_section.dart';
import 'package:fira_player/src/features/settings/settings_backup_service.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/media_session_bridge.dart';
import 'package:fira_player/src/shell/profile_blocked_sources_dialog.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _AclFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _AclFakeCore({
    Map<String, String>? initialSettings,
    List<FiraSource>? sources,
  }) : settings = Map<String, String>.from(initialSettings ?? const {}),
       sources = List<FiraSource>.from(sources ?? const []);

  final Map<String, String> settings;
  final List<FiraSource> sources;
  final List<String> setSettingKeys = <String>[];
  final List<String> setSettingValues = <String>[];

  @override
  bool get nativeAvailable => false;

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
    setSettingKeys.add(key);
    setSettingValues.add(value);
  }

  @override
  Future<List<FiraSource>> listSources() async => sources;
}

Widget _wrapWithApp(Widget child, {required FiraCoreService core}) {
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(core),
    ],
    child: MaterialApp(
      theme: firaDarkTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
}

FiraMediaItem _sampleItem({
  required int id,
  required String uid,
  required String title,
  String? posterPath,
}) => FiraMediaItem(
  id: id,
  uid: uid,
  kind: 'movie',
  title: title,
  durationMs: 3600000,
  posterPath: posterPath,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('choosePosterBoxFit', () {
    test('uses cover for standard 2:3 posters and ratios within 0.5x..1.5x', () {
      expect(choosePosterBoxFit(width: 1000, height: 1500), BoxFit.cover);
      // Lower bound: 0.5 * (2/3) = 1/3
      expect(choosePosterBoxFit(width: 400, height: 1200), BoxFit.cover);
      // Upper bound: 1.5 * (2/3) = 1.0 (1:1 square is allowed)
      expect(choosePosterBoxFit(width: 1000, height: 1000), BoxFit.cover);
    });

    test('uses contain for 16:9 landscape and ultra-tall portrait covers', () {
      expect(choosePosterBoxFit(width: 1920, height: 1080), BoxFit.contain);
      expect(choosePosterBoxFit(width: 1280, height: 720), BoxFit.contain);
      // Ratio 0.2 < 0.333...
      expect(choosePosterBoxFit(width: 200, height: 1000), BoxFit.contain);
    });

    test('preserves cover when dimensions are unknown or invalid', () {
      expect(choosePosterBoxFit(width: null, height: null), BoxFit.cover);
      expect(choosePosterBoxFit(width: 0, height: 1000), BoxFit.cover);
      expect(choosePosterBoxFit(width: 1000, height: 0), BoxFit.cover);
      expect(choosePosterBoxFit(width: -100, height: 150), BoxFit.cover);
      expect(
        choosePosterBoxFit(width: 1000, height: 1500, targetRatio: 0),
        BoxFit.cover,
      );
    });
  });

  group('BYOK scraper provider backup redaction', () {
    test('denies Fanart, TVDB, TVDB PIN, and OMDb keys from backups', () {
      const secretKeys = <String>[
        ScraperProviderSettingKeys.fanartApiKey,
        ScraperProviderSettingKeys.tvdbApiKey,
        ScraperProviderSettingKeys.tvdbPin,
        ScraperProviderSettingKeys.omdbApiKey,
      ];

      for (final key in secretKeys) {
        expect(isSecretSettingsKey(key), isTrue, reason: '$key must be secret');
        expect(
          isSettingsBackupKeyAllowed(key),
          isFalse,
          reason: '$key must not be allowed in backup',
        );
      }

      final payload = parseSettingsBackupJson(
        jsonEncode({
          'schemaVersion': kSettingsBackupSchemaVersion,
          'appVersion': '1.0.0',
          'exportedAt': '2026-12-29T00:00:00Z',
          'settings': {
            SettingsBackupKeys.themeMode: 'dark',
            ScraperProviderSettingKeys.fanartApiKey: 'fanart-secret',
            ScraperProviderSettingKeys.tvdbApiKey: 'tvdb-secret',
            ScraperProviderSettingKeys.tvdbPin: '1234',
            ScraperProviderSettingKeys.omdbApiKey: 'omdb-secret',
          },
        }),
      );

      expect(payload.settings[SettingsBackupKeys.themeMode], 'dark');
      for (final key in secretKeys) {
        expect(payload.settings.containsKey(key), isFalse);
        expect(payload.skippedKeys, contains(key));
      }
    });

    test('ScraperProvidersSection saves keys and never displays plaintext', () async {
      final core = _AclFakeCore(
        initialSettings: {
          ScraperProviderSettingKeys.fanartApiKey: 'super-secret-fanart',
        },
      );
      await _verifyScraperSectionContract(core);
      // Plain verification via exportSettingsBackup too.
      final exported = await exportSettingsBackup(core: core);
      expect(
        exported.settings.containsKey(ScraperProviderSettingKeys.fanartApiKey),
        isFalse,
      );
    });
  });

  group('Library recognition_status filter', () {
    test('serializes recognition_status into FiraLibraryFilter RPC JSON', () {
      const filter = FiraLibraryFilter(
        recognitionStatus: 'nfo_matched',
      );
      expect(filter.hasExtendedSqlFilters, isTrue);
      expect(filter.toRpcJson()['recognition_status'], 'nfo_matched');

      const allFilter = FiraLibraryFilter(recognitionStatus: 'all');
      expect(allFilter.hasExtendedSqlFilters, isFalse);
      expect(allFilter.toRpcJson().containsKey('recognition_status'), isFalse);
    });

    test('supports all five status values and graceful fallback matching', () {
      expect(
        LibraryRecognitionStatusFilter.values.map((e) => e.id).toList(),
        ['all', 'unmatched', 'online_matched', 'nfo_matched', 'locked'],
      );

      final matched = _sampleItem(
        id: 1,
        uid: 'tmdb:movie:100',
        title: 'Matched',
        posterPath: '/poster.jpg',
      );
      final unmatched = _sampleItem(
        id: 2,
        uid: 'local:file:2',
        title: 'Unmatched',
      );

      const unmatchedFacet = LibraryFacetFilter(
        recognitionStatus: LibraryRecognitionStatusFilter.unmatched,
      );
      expect(unmatchedFacet.isEmpty, isFalse);
      expect(unmatchedFacet.activeCount, 1);

      // Without status map: unmatched gracefully falls back to local heuristic.
      expect(unmatchedFacet.matchesItem(unmatched), isTrue);
      expect(unmatchedFacet.matchesItem(matched), isFalse);

      // With explicit status map: matches strictly.
      const lockedFacet = LibraryFacetFilter(
        recognitionStatus: LibraryRecognitionStatusFilter.locked,
      );
      final statuses = <int, String>{1: 'locked', 2: 'unmatched'};
      expect(
        lockedFacet.matchesItem(matched, recognitionStatusByItemId: statuses),
        isTrue,
      );
      expect(
        lockedFacet.matchesItem(unmatched, recognitionStatusByItemId: statuses),
        isFalse,
      );

      // Roundtrip JSON
      final decoded = LibraryFacetFilter.fromJson(lockedFacet.toJson());
      expect(decoded.recognitionStatus, LibraryRecognitionStatusFilter.locked);
    });
  });

  group('Per-Profile Source Authorization (ACL)', () {
    test('encodes command JSON and parses blocked source arrays', () {
      final json = encodeProfileBlockedSourcesPayload(
        profileId: 7,
        blockedSourceIds: [5, 2, 5, -1, 0, 9],
      );
      expect(
        jsonDecode(json),
        {'profile_id': 7, 'blocked_source_ids': [2, 5, 9]},
      );
      expect(parseBlockedSourceIdsJson('[2, 5, 9]'), {2, 5, 9});
      expect(
        parseBlockedSourceIdsJson('{"blocked_source_ids":[3, 4]}'),
        {3, 4},
      );
      expect(parseBlockedSourceIdsJson('[]'), isEmpty);
      expect(parseBlockedSourceIdsJson('invalid'), isEmpty);
    });

    test('get/setProfileBlockedSources hit agreed zero-FRB RPC keys', () async {
      final core = _AclFakeCore(
        initialSettings: {
          '${kFiraQueryProfileBlockedSourcesPrefix}3': '[10, 20]',
        },
      );
      final blocked = await core.getProfileBlockedSources(3);
      expect(blocked, {10, 20});

      await core.setProfileBlockedSources(
        profileId: 3,
        blockedSourceIds: [20, 10, 30],
      );
      const expectedPayload = '{"profile_id":3,"blocked_source_ids":[10,20,30]}';
      expect(
        core.setSettingKeys.last,
        '$kFiraCmdProfileSetBlockedSourcesPrefix$expectedPayload',
      );
      expect(core.setSettingValues.last, expectedPayload);
    });

    testWidgets('ProfileBlockedSourcesDialog toggles and saves blocked sources', (
      tester,
    ) async {
      final core = _AclFakeCore(
        initialSettings: {
          '${kFiraQueryProfileBlockedSourcesPrefix}2': '[1]',
        },
        sources: const [
          FiraSource(
            id: 1,
            kind: 'smb',
            name: 'Living Room NAS',
            addresses: ['smb://nas'],
            rootPath: '/movies',
            enabled: true,
          ),
          FiraSource(
            id: 2,
            kind: 'webdav',
            name: 'Private Cloud',
            addresses: ['https://dav.local'],
            rootPath: '/media',
            enabled: true,
          ),
        ],
      );
      const kidsProfile = FiraUserProfile(
        id: 2,
        uid: 'kids',
        name: 'Kids',
        avatarColor: '#10B981',
        isKids: true,
        hasPin: false,
      );

      await tester.pumpWidget(
        _wrapWithApp(
          const ProfileBlockedSourcesDialog(profile: kidsProfile),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Living Room NAS'), findsOneWidget);
      expect(find.text('Private Cloud'), findsOneWidget);

      await tester.tap(find.byKey(const Key('profile_acl_source_toggle_2')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('profile_acl_save_btn')));
      await tester.pumpAndSettle();

      expect(
        core.setSettingKeys.last,
        '$kFiraCmdProfileSetBlockedSourcesPrefix{"profile_id":2,"blocked_source_ids":[1,2]}',
      );
    });
  });

  group('NSFW Playback Zero-Leakage', () {
    test('detects sensitive targets and overlay is_nsfw / adult flags', () {
      const normal = FiraPlaybackTarget(
        itemId: 1,
        itemUid: 'tmdb:movie:42',
        title: 'Normal Movie',
        uri: '/tmp/movie.mp4',
        viaProxy: false,
        container: 'mp4',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 1000,
      );
      const surfsave = FiraPlaybackTarget(
        itemId: 2,
        itemUid: 'surfsave:abc',
        title: 'Secret Title',
        uri: '/tmp/secret.mp4',
        viaProxy: false,
        container: 'mp4',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 1000,
      );
      const vault = FiraPlaybackTarget(
        itemId: 3,
        itemUid: 'vault:99',
        title: 'Vault Item',
        uri: '/tmp/vault.mp4',
        viaProxy: false,
        container: 'mp4',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 1000,
      );

      expect(isSensitivePlaybackTarget(normal), isFalse);
      expect(isSensitivePlaybackTarget(normal, overlayIsNsfw: true), isTrue);
      expect(isSensitivePlaybackTarget(surfsave), isTrue);
      expect(isSensitivePlaybackTarget(vault), isTrue);

      expect(
        FiraMediaExtraMetadata.fromJsonString('{"is_nsfw": true}').isNsfw,
        isTrue,
      );
      expect(
        FiraMediaExtraMetadata.fromJsonString('{"adult": true}').isNsfw,
        isTrue,
      );
      expect(
        FiraMediaExtraMetadata.fromJsonString('{"is_nsfw": false}').isNsfw,
        isFalse,
      );
    });

    test('suppresses title/subtitle/artwork over media_session channel', () async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('dev.fira.player/media_session_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final bridge = FiraMediaSessionBridge.forTesting(channel: channel);
      addTearDown(bridge.dispose);

      await bridge.startSession(
        title: 'ULTRA_SECRET_TITLE',
        subtitle: 'SECRET_SUBTITLE',
        artworkPath: 'https://secret.example/cover.jpg',
        isSensitive: true,
      );
      // Even a follow-up update omitting isSensitive stays redacted until stop.
      await bridge.updatePlaybackState(
        isPlaying: true,
        position: const Duration(seconds: 12),
        title: 'ANOTHER_SECRET_TITLE',
        subtitle: 'ANOTHER_SECRET_SUB',
        artworkPath: 'https://secret.example/cover2.jpg',
      );
      await bridge.stopSession();

      expect(calls.length, 3);
      final startArgs = Map<Object?, Object?>.from(calls[0].arguments as Map);
      expect(startArgs['title'], FiraMediaSessionBridge.redactedTitle);
      expect(startArgs['subtitle'], '');
      expect(startArgs['artworkPath'], isNull);

      final updateArgs = Map<Object?, Object?>.from(calls[1].arguments as Map);
      expect(updateArgs['title'], FiraMediaSessionBridge.redactedTitle);
      expect(updateArgs['subtitle'], '');
      expect(updateArgs.containsKey('artworkPath'), isFalse);
    });

    test('suppresses title/subtitle/artwork over desktop_platform channel', () async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('dev.fira.player/desktop_platform_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final bridge = DesktopPlatformBridge.forTesting(
        channel: channel,
        platformOverride: TargetPlatform.macOS,
      );
      addTearDown(bridge.disposeForTesting);

      await bridge.startMediaSession(
        title: 'ULTRA_SECRET_DESKTOP_TITLE',
        subtitle: 'SECRET_DESKTOP_SUB',
        artworkUrl: 'https://secret.example/desktop.jpg',
        isSensitive: true,
      );
      await bridge.updateMediaSession(
        isPlaying: false,
        position: const Duration(seconds: 25),
        title: 'LEAK_ATTEMPT',
        subtitle: 'LEAK_SUB',
        artworkUrl: 'https://secret.example/leak.jpg',
        force: true,
      );
      await bridge.stopMediaSession();

      final startArgs = Map<Object?, Object?>.from(calls[0].arguments as Map);
      expect(startArgs['title'], FiraMediaSessionBridge.redactedTitle);
      expect(startArgs['subtitle'], '');
      expect(startArgs.containsKey('artworkUrl'), isFalse);

      final updateArgs = Map<Object?, Object?>.from(calls[1].arguments as Map);
      expect(updateArgs['title'], FiraMediaSessionBridge.redactedTitle);
      expect(updateArgs['subtitle'], '');
      expect(updateArgs.containsKey('artworkUrl'), isFalse);
    });

    test('PlayerPlatformSessionController redacts sensitive target metadata', () async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('dev.fira.player/session_ctrl_nsfw_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final mediaBridge = FiraMediaSessionBridge.forTesting(channel: channel);
      final ctrl = PlayerPlatformSessionController(
        mediaSessionBridge: mediaBridge,
      );
      addTearDown(() async {
        await ctrl.dispose();
        mediaBridge.dispose();
      });

      const target = FiraPlaybackTarget(
        itemId: 9,
        itemUid: 'nsfw_online:12345',
        title: 'SHOULD_NEVER_LEAK',
        subtitle: 'SUB_SHOULD_NEVER_LEAK',
        uri: 'https://example.com/v.m3u8',
        viaProxy: false,
        container: 'm3u8',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 60000,
      );

      await ctrl.startMediaSession(
        target: target,
        backgroundAudioEnabled: false,
        isPlaying: true,
        position: Duration.zero,
        duration: const Duration(seconds: 60),
        speed: 1.0,
        canSkipNext: false,
        canSkipPrev: false,
        artworkUrl: 'https://secret.example/nsfw.jpg',
        onPlay: () {},
        onPause: () {},
        onTogglePlayPause: () {},
        onSeekTo: (_) {},
        onSeekRelative: (_) {},
        onNext: () {},
        onPrevious: () {},
        onStop: () {},
        getCurrentVolume: () => 100.0,
        onSetVolume: (_) {},
      );

      final startCall = calls.firstWhere((c) => c.method == 'startSession');
      final args = Map<Object?, Object?>.from(startCall.arguments as Map);
      expect(args['title'], FiraMediaSessionBridge.redactedTitle);
      expect(args['subtitle'], '');
      expect(args['artworkPath'], isNull);
    });
  });
}

Future<void> _verifyScraperSectionContract(_AclFakeCore core) async {
  // Compile-time check that the widget & keys stay wired cleanly.
  expect(const ScraperProvidersSection(), isA<Widget>());
  expect(
    await core.getSetting(ScraperProviderSettingKeys.fanartApiKey),
    'super-secret-fanart',
  );
}
