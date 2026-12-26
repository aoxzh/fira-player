import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/media_context_menu.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/settings/auto_sync_controller.dart';
import 'package:fira_player/src/features/settings/family_profiles_card.dart';
import 'package:fira_player/src/features/settings/media_integrations_card.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/features/settings/scrobbler_settings_card.dart';
import 'package:fira_player/src/features/sources/network_source_dialog.dart';
import 'package:fira_player/src/features/sources/server_source_dialog.dart';
import 'package:fira_player/src/features/sources/tls_certificate_guard.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shell/profile_switcher_sheet.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Phase2FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = {};
  final List<int> clearedWatchProgressIds = [];
  final List<(int, bool)> setWatchedCalls = [];
  final List<({String kind, String address, bool allowInsecureTls})>
  testSourceCalls = [];
  final List<({String kind, String name, String address, bool allowInsecureTls})>
  addSourceCalls = [];
  final List<({int sourceId, bool? allowInsecureTls})> updateSourceCalls = [];
  final List<({String kind, String address, bool allowInsecureTls})>
  loginServerCalls = [];

  bool failNextTestWithTlsError = false;
  bool failNextLoginWithTlsError = false;

  int traktPlaybackSyncCalls = 0;
  FiraTraktPlaybackSyncReport nextTraktPlaybackReport =
      const FiraTraktPlaybackSyncReport(
        pulled: 4,
        matched: 3,
        updated: 2,
        skipped: 1,
      );
  Object? traktSyncError;

  List<FiraUserProfile> profiles = [
    FiraUserProfile.defaultOwner,
    const FiraUserProfile(
      id: 2,
      uid: 'prof_kids',
      name: 'Mia',
      avatarColor: '#2EC4B6',
      isKids: true,
      maxRating: 'PG',
      hasPin: false,
    ),
    const FiraUserProfile(
      id: 3,
      uid: 'prof_alex',
      name: 'Alex',
      avatarColor: '#3A86FF',
      isKids: false,
      maxRating: 'PG-13',
      hasPin: true,
    ),
  ];
  int activeProfileId = 1;
  final Map<int, String> profilePins = {3: '2468'};
  final List<int> listContinueWatchingForProfileCalls = [];
  final List<int> listMediaForProfileCalls = [];
  int listContinueWatchingCalls = 0;
  int listMediaCalls = 0;

  @override
  bool get nativeAvailable => false;

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 20}) async {
    listContinueWatchingCalls += 1;
    return const [
      FiraMediaItem(
        id: 1,
        uid: 'movie:owner',
        kind: 'movie',
        title: 'Owner Movie',
        durationMs: 7200000,
        positionMs: 600000,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ];
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async {
    listMediaCalls += 1;
    return const [
      FiraMediaItem(
        id: 1,
        uid: 'movie:owner',
        kind: 'movie',
        title: 'Owner Movie',
        durationMs: 7200000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ];
  }

  @override
  Future<bool> ensureInitialized() async => true;

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<FiraSyncConfig> getSyncConfig() async =>
      const FiraSyncConfig(enabled: false);

  @override
  Future<void> testSource({
    required String kind,
    required String address,
    String rootPath = '',
    String? username,
    String? password,
    String? credentialRef,
    bool allowInsecureTls = false,
  }) async {
    testSourceCalls.add((
      kind: kind,
      address: address,
      allowInsecureTls: allowInsecureTls,
    ));
    if (failNextTestWithTlsError && !allowInsecureTls) {
      throw Exception('TLS handshake failed: self-signed certificate');
    }
  }

  @override
  Future<String> loginServer({
    required String kind,
    required String address,
    required String username,
    required String password,
    bool allowInsecureTls = false,
  }) async {
    loginServerCalls.add((
      kind: kind,
      address: address,
      allowInsecureTls: allowInsecureTls,
    ));
    if (failNextLoginWithTlsError && !allowInsecureTls) {
      throw Exception('invalid peer certificate: UnknownIssuer');
    }
    return 'cred_test_server_1';
  }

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
    addSourceCalls.add((
      kind: kind,
      name: name,
      address: address,
      allowInsecureTls: allowInsecureTls,
    ));
    return 42;
  }

  @override
  Future<void> updateSource({
    required int sourceId,
    required String kind,
    required String name,
    required List<String> addresses,
    String rootPath = '',
    String? username,
    String? existingCredentialRef,
    String? newPassword,
    bool clearPassword = false,
    bool? allowInsecureTls,
  }) async {
    updateSourceCalls.add((
      sourceId: sourceId,
      allowInsecureTls: allowInsecureTls,
    ));
  }

  @override
  Future<void>? onSetSourceScanMode(int sourceId, String scanMode) async {}

  @override
  Future<void>? onClearWatchProgress(int itemId) async {
    clearedWatchProgressIds.add(itemId);
  }

  @override
  Future<void>? onSetItemWatched(int itemId, {required bool watched}) async {
    setWatchedCalls.add((itemId, watched));
  }

  @override
  Future<FiraTraktPlaybackSyncReport>? onTraktSyncPlaybackProgress({
    int? limit,
  }) async {
    traktPlaybackSyncCalls += 1;
    if (traktSyncError != null) {
      throw traktSyncError!;
    }
    return nextTraktPlaybackReport;
  }

  @override
  Future<List<FiraUserProfile>>? onListProfiles() async =>
      List<FiraUserProfile>.unmodifiable(profiles);

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async => profiles.firstWhere(
    (p) => p.id == activeProfileId,
    orElse: () => profiles.first,
  );

  @override
  Future<FiraUserProfile>? onSetActiveProfile(int profileId) async {
    activeProfileId = profileId;
    return profiles.firstWhere((p) => p.id == profileId);
  }

  @override
  Future<FiraUserProfile>? onCreateProfile({
    required String name,
    String? avatarColor,
    required bool isKids,
    String? maxRating,
    String? pin,
  }) async {
    final nextId =
        profiles.fold<int>(0, (m, p) => p.id > m ? p.id : m) + 1;
    final created = FiraUserProfile(
      id: nextId,
      uid: 'prof_$nextId',
      name: name,
      avatarColor: avatarColor ?? '#FF6B1A',
      isKids: isKids,
      maxRating: maxRating,
      hasPin: pin != null && pin.isNotEmpty,
    );
    if (pin != null && pin.isNotEmpty) {
      profilePins[nextId] = pin;
    }
    profiles = [...profiles, created];
    return created;
  }

  @override
  Future<FiraUserProfile>? onUpdateProfile({
    required int profileId,
    String? name,
    String? avatarColor,
    bool? isKids,
    String? maxRating,
    bool clearMaxRating = false,
    String? pin,
    bool clearPin = false,
  }) async {
    final idx = profiles.indexWhere((p) => p.id == profileId);
    final old = profiles[idx];
    if (clearPin) {
      profilePins.remove(profileId);
    } else if (pin != null && pin.isNotEmpty) {
      profilePins[profileId] = pin;
    }
    final updated = FiraUserProfile(
      id: old.id,
      uid: old.uid,
      name: name ?? old.name,
      avatarColor: avatarColor ?? old.avatarColor,
      isKids: isKids ?? old.isKids,
      maxRating: clearMaxRating ? null : (maxRating ?? old.maxRating),
      hasPin: profilePins.containsKey(profileId),
    );
    profiles = [
      for (var i = 0; i < profiles.length; i++) i == idx ? updated : profiles[i],
    ];
    return updated;
  }

  @override
  Future<bool>? onDeleteProfile(int profileId) async {
    profiles = profiles.where((p) => p.id != profileId).toList();
    profilePins.remove(profileId);
    if (activeProfileId == profileId) activeProfileId = 1;
    return true;
  }

  @override
  Future<bool>? onVerifyProfilePin(int profileId, String pin) async {
    final expected = profilePins[profileId];
    if (expected == null) return true;
    return expected == pin;
  }

  @override
  Future<List<FiraMediaItem>>? onListContinueWatchingForProfile({
    required int profileId,
    int limit = 30,
  }) async {
    listContinueWatchingForProfileCalls.add(profileId);
    return const [
      FiraMediaItem(
        id: 2,
        uid: 'movie:kids',
        kind: 'movie',
        title: 'Totoro',
        durationMs: 5160000,
        positionMs: 300000,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ];
  }

  @override
  Future<List<FiraMediaItem>>? onListMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 200,
    int offset = 0,
  }) async {
    listMediaForProfileCalls.add(profileId);
    return const [
      FiraMediaItem(
        id: 2,
        uid: 'movie:kids',
        kind: 'movie',
        title: 'Totoro',
        durationMs: 5160000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ];
  }
}

class _FixedScrobblerStore extends ScrobblerSettingsStore {
  const _FixedScrobblerStore(this.settings)
    : super(memoryOnly: true, useNativeKeychain: false);

  final ScrobblerSettings settings;

  @override
  Future<ScrobblerSettings> load() async => settings;
}

Widget _wrapTestApp(
  Widget child, {
  required _Phase2FakeCore core,
  ScrobblerSettings? scrobblerSettings,
}) {
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(core),
      if (scrobblerSettings != null)
        scrobblerSettingsStoreProvider.overrideWithValue(
          _FixedScrobblerStore(scrobblerSettings),
        ),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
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
  group('Deliverable 1: Opt-in Self-Signed TLS (allow_insecure_tls)', () {
    test('isTlsCertificateError detects cert errors without false positives', () {
      expect(
        isTlsCertificateError(Exception('TLS handshake: self-signed certificate')),
        isTrue,
      );
      expect(
        isTlsCertificateError(Exception('invalid peer certificate: UnknownIssuer')),
        isTrue,
      );
      expect(
        isTlsCertificateError(Exception('x509: certificate signed by unknown authority')),
        isTrue,
      );
      expect(
        isTlsCertificateError(Exception('HTTP 401 Unauthorized')),
        isFalse,
      );
      expect(
        isTlsCertificateError(Exception('Connection refused')),
        isFalse,
      );
    });

    testWidgets(
      'NetworkSourceDialog requires explicit confirmation on TLS error and never auto-enables',
      (tester) async {
        final core = _Phase2FakeCore()..failNextTestWithTlsError = true;
        await tester.pumpWidget(
          _wrapTestApp(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showNetworkSourceDialog(
                  context,
                  existing: const FiraSource(
                    id: 7,
                    kind: 'webdav',
                    name: 'Home NAS',
                    addresses: ['https://nas.local:5006/dav'],
                    rootPath: '',
                    enabled: true,
                    allowInsecureTls: false,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
            core: core,
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final tlsSwitch = find.byKey(
          const Key('network_allow_insecure_tls_switch'),
        );
        expect(tlsSwitch, findsOneWidget);
        expect(tester.widget<SwitchListTile>(tlsSwitch).value, isFalse);

        // Trigger Test Connection -> TLS error -> confirmation dialog opens.
        await tester.tap(find.byIcon(Icons.wifi_tethering_rounded));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('insecure_tls_confirm_dialog')),
          findsOneWidget,
        );
        expect(core.testSourceCalls.length, 1);
        expect(core.testSourceCalls.first.allowInsecureTls, isFalse);

        // Cancelling keeps allow_insecure_tls false (never silently enabled).
        await tester.tap(find.byKey(const Key('insecure_tls_cancel_btn')));
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(tlsSwitch).value, isFalse);

        // Trigger again and explicitly confirm -> retries with allowInsecureTls: true.
        await tester.tap(find.byIcon(Icons.wifi_tethering_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('insecure_tls_confirm_btn')));
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(tlsSwitch).value, isTrue);
        expect(core.testSourceCalls.last.allowInsecureTls, isTrue);

        // Saving persists allowInsecureTls: true via updateSource.
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
        expect(core.updateSourceCalls.single.allowInsecureTls, isTrue);
      },
    );

    testWidgets(
      'ServerSourceDialog prompts on TLS login failure and passes allowInsecureTls on save',
      (tester) async {
        final core = _Phase2FakeCore()..failNextLoginWithTlsError = true;
        await tester.pumpWidget(
          _wrapTestApp(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showServerSourceDialog(context),
                child: const Text('OpenServer'),
              ),
            ),
            core: core,
          ),
        );

        await tester.tap(find.text('OpenServer'));
        await tester.pumpAndSettle();

        final tlsSwitch = find.byKey(
          const Key('server_allow_insecure_tls_switch'),
        );
        expect(tlsSwitch, findsOneWidget);
        expect(tester.widget<SwitchListTile>(tlsSwitch).value, isFalse);

        await tester.enterText(
          find.byKey(const Key('server_primary_address')),
          'https://jf.local:8920',
        );
        final textFields = find.byType(TextField);
        // Fill username & password fields (Jellyfin)
        await tester.enterText(textFields.at(2), 'alice');
        await tester.enterText(textFields.at(3), 'secret');
        await tester.pump();

        // Tap Sign In -> hits TLS error -> confirmation dialog opens.
        await tester.ensureVisible(find.byIcon(Icons.login_rounded));
        await tester.tap(find.byIcon(Icons.login_rounded));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('insecure_tls_confirm_dialog')),
          findsOneWidget,
        );
        expect(core.loginServerCalls.first.allowInsecureTls, isFalse);

        await tester.tap(find.byKey(const Key('insecure_tls_confirm_btn')));
        await tester.pumpAndSettle();
        expect(core.loginServerCalls.last.allowInsecureTls, isTrue);
        expect(tester.widget<SwitchListTile>(tlsSwitch).value, isTrue);

        // Save passes allowInsecureTls: true to addSource.
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
        expect(core.addSourceCalls.single.allowInsecureTls, isTrue);
      },
    );
  });

  group('Deliverable 2: Continue Watching Remove & Play from Start', () {
    testWidgets(
      'HomePage CW context menu clears watch progress without marking watched and multi-copy sheet removes all copies',
      (tester) async {
        final core = _Phase2FakeCore();
        const singleItem = FiraMediaItem(
          id: 101,
          uid: 'tmdb:movie:27205',
          kind: 'movie',
          title: 'Inception',
          year: 2010,
          durationMs: 8880000,
          positionMs: 1200000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        const copyA = FiraMediaItem(
          id: 201,
          uid: 'smb:tmdb:movie:157336',
          kind: 'movie',
          title: 'Interstellar',
          year: 2014,
          durationMs: 10140000,
          positionMs: 2400000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        const copyB = FiraMediaItem(
          id: 202,
          uid: 'jellyfin:tmdb:movie:157336',
          kind: 'movie',
          title: 'Interstellar',
          year: 2014,
          durationMs: 10140000,
          positionMs: 1800000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );

        await tester.pumpWidget(
          _wrapTestApp(
            HomePage(
              onOpenSources: () {},
              initialContinueWatching: const [singleItem, copyA, copyB],
              initialNextUp: const [],
              initialRecent: const [singleItem],
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Right-click single-copy Continue Watching card (scroll past hero banner).
        final inceptionCard = find.byType(ContinueWatchingCard).first;
        await tester.ensureVisible(inceptionCard);
        await tester.pumpAndSettle();
        final pos = tester.getCenter(inceptionCard);
        await tester.tapAt(pos, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('media_ctx_playFromStart')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('media_ctx_removeFromContinueWatching')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('media_ctx_removeFromContinueWatching')),
        );
        await tester.pumpAndSettle();

        expect(core.clearedWatchProgressIds, contains(101));
        expect(core.setWatchedCalls, isEmpty);

        // Open multi-copy Continue Watching sheet and tap "Remove All Copies".
        final copiesPill = find.byKey(const Key('cw_copies_pill_201'));
        expect(copiesPill, findsOneWidget);
        await tester.tap(copiesPill);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('cw_copy_play_start_201')), findsOneWidget);
        expect(find.byKey(const Key('cw_copy_remove_201')), findsOneWidget);
        expect(find.byKey(const Key('cw_remove_all_copies_btn')), findsOneWidget);

        await tester.tap(find.byKey(const Key('cw_remove_all_copies_btn')));
        await tester.pumpAndSettle();

        expect(core.clearedWatchProgressIds, containsAll([201, 202]));
      },
    );

    testWidgets(
      'executeMediaQuickAction dispatches playFromStart callback',
      (tester) async {
        final core = _Phase2FakeCore();
        var startedFromBeginning = false;
        const item = FiraMediaItem(
          id: 55,
          uid: 'movie:55',
          kind: 'movie',
          title: 'Dune',
          durationMs: 9000000,
          positionMs: 3000000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );

        await tester.pumpWidget(
          _wrapTestApp(
            Consumer(
              builder: (context, ref, _) => ElevatedButton(
                onPressed: () => executeMediaQuickAction(
                  context: context,
                  ref: ref,
                  item: item,
                  action: MediaQuickAction.playFromStart,
                  onPlayFromStart: () => startedFromBeginning = true,
                ),
                child: const Text('Run'),
              ),
            ),
            core: core,
          ),
        );
        await tester.tap(find.text('Run'));
        await tester.pumpAndSettle();
        expect(startedFromBeginning, isTrue);
      },
    );
  });

  group('Deliverable 3: Trakt /sync/playback Sync & Auto-Sync', () {
    test(
      'AutoSyncController runs Trakt playback sync on startup when Trakt OAuth is linked',
      () async {
        final core = _Phase2FakeCore();
        final now = DateTime(2026, 12, 27, 9, 0);
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(core),
            autoSyncClockProvider.overrideWithValue(() => now),
            scrobblerSettingsStoreProvider.overrideWithValue(
              const _FixedScrobblerStore(
                ScrobblerSettings(hasTraktAccessToken: true),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Wait for ScrobblerSettingsNotifier async hydrate.
        container.read(scrobblerSettingsProvider);
        await Future<void>.delayed(Duration.zero);

        final ok = await container
            .read(autoSyncControllerProvider.notifier)
            .onCoreReady();
        expect(ok, isTrue);
        expect(core.traktPlaybackSyncCalls, 1);
        final st = container.read(autoSyncControllerProvider);
        expect(st.lastTraktPlaybackReport?.pulled, 4);
        expect(st.lastTraktPlaybackReport?.updated, 2);
        expect(st.lastTraktSyncAt, now);
      },
    );

    testWidgets(
      'MediaIntegrationsCard triggers manual Trakt playback sync and shows summary',
      (tester) async {
        final core = _Phase2FakeCore();
        await tester.pumpWidget(
          _wrapTestApp(
            const SingleChildScrollView(child: MediaIntegrationsCard()),
            core: core,
            scrobblerSettings: const ScrobblerSettings(
              hasTraktAccessToken: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btn = find.byKey(const Key('settings_trakt_sync_playback_btn'));
        expect(btn, findsOneWidget);
        await tester.tap(btn);
        await tester.pumpAndSettle();

        expect(core.traktPlaybackSyncCalls, 1);
        expect(find.textContaining('4 pulled'), findsWidgets);
        expect(find.textContaining('2 updated'), findsWidgets);
      },
    );
  });

  group('Deliverable 4: Family Profiles & Parental Controls', () {
    test('resolvePinGateProfile enforces PIN on locked target and exiting Kids Mode', () {
      const ownerWithPin = FiraUserProfile(
        id: 1,
        uid: 'owner',
        name: 'Owner',
        avatarColor: '#FF6B1A',
        isKids: false,
        hasPin: true,
      );
      const kidsNoPin = FiraUserProfile(
        id: 2,
        uid: 'prof_kids',
        name: 'Mia',
        avatarColor: '#2EC4B6',
        isKids: true,
        maxRating: 'PG',
        hasPin: false,
      );
      const adultUnlocked = FiraUserProfile(
        id: 3,
        uid: 'prof_guest',
        name: 'Guest',
        avatarColor: '#3A86FF',
        isKids: false,
        hasPin: false,
      );
      const adultLocked = FiraUserProfile(
        id: 4,
        uid: 'prof_locked',
        name: 'Alex',
        avatarColor: '#8338EC',
        isKids: false,
        hasPin: true,
      );
      final all = [ownerWithPin, kidsNoPin, adultUnlocked, adultLocked];

      // Entering PIN-locked profile -> verifies target PIN.
      expect(
        resolvePinGateProfile(
          current: adultUnlocked,
          target: adultLocked,
          allProfiles: all,
        )?.id,
        adultLocked.id,
      );

      // Leaving Kids Mode into unlocked adult -> requires Owner PIN!
      expect(
        resolvePinGateProfile(
          current: kidsNoPin,
          target: adultUnlocked,
          allProfiles: all,
        )?.id,
        ownerWithPin.id,
      );

      // Same profile -> no PIN needed.
      expect(
        resolvePinGateProfile(
          current: kidsNoPin,
          target: kidsNoPin,
          allProfiles: all,
        ),
        isNull,
      );
    });

    testWidgets(
      'Profile Switcher enforces PIN keypad verification before switching to locked profile',
      (tester) async {
        final core = _Phase2FakeCore();
        await tester.pumpWidget(
          _wrapTestApp(
            Consumer(
              builder: (context, ref, _) => ElevatedButton(
                onPressed: () => showProfileSwitcherSheet(context, ref),
                child: const Text('Switch'),
              ),
            ),
            core: core,
          ),
        );

        await tester.tap(find.text('Switch'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('profile_switcher_item_1')), findsOneWidget);
        expect(find.byKey(const Key('profile_switcher_item_2')), findsOneWidget);
        expect(find.byKey(const Key('profile_switcher_item_3')), findsOneWidget);

        // Tap PIN-locked Alex (id: 3) -> PIN dialog opens.
        await tester.tap(find.byKey(const Key('profile_switcher_item_3')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('profile_pin_dialog')), findsOneWidget);

        // Enter wrong PIN via TV keypad -> shows error, does NOT switch.
        for (final d in ['1', '1', '1', '1']) {
          await tester.tap(find.byKey(Key('pin_pad_$d')));
        }
        await tester.tap(find.byKey(const Key('profile_pin_submit_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('profile_pin_error')), findsOneWidget);
        expect(core.activeProfileId, 1);

        // Enter correct PIN (2468) -> unlocks & switches to profile 3.
        for (final d in ['2', '4', '6', '8']) {
          await tester.tap(find.byKey(Key('pin_pad_$d')));
        }
        await tester.tap(find.byKey(const Key('profile_pin_submit_btn')));
        await tester.pumpAndSettle();
        expect(core.activeProfileId, 3);
      },
    );

    testWidgets(
      'FamilyProfilesSettingsCard creates a Kids profile with rating ceiling & PIN, and protects Owner from delete',
      (tester) async {
        final core = _Phase2FakeCore();
        await tester.pumpWidget(
          _wrapTestApp(
            const SingleChildScrollView(child: FamilyProfilesSettingsCard()),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Owner has no delete icon; Mia (id: 2) has delete icon.
        expect(find.byKey(const Key('settings_profile_delete_1')), findsNothing);
        expect(find.byKey(const Key('settings_profile_delete_2')), findsOneWidget);

        // Open Create Profile dialog.
        await tester.tap(find.byKey(const Key('settings_add_profile_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('profile_editor_name_field')),
          'Leo',
        );
        await tester.tap(find.byKey(const Key('profile_editor_kids_switch')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('profile_editor_pin_field')),
          '4321',
        );
        await tester.tap(find.byKey(const Key('profile_editor_save_btn')));
        await tester.pumpAndSettle();

        final leo = core.profiles.firstWhere((p) => p.name == 'Leo');
        expect(leo.isKids, isTrue);
        expect(leo.maxRating, 'PG');
        expect(leo.hasPin, isTrue);
        expect(core.profilePins[leo.id], '4321');
      },
    );

    testWidgets(
      'Security regression: non-Kids profile must verify target PIN before editing or deleting PIN-locked profile, and Owner cannot toggle Kids Mode',
      (tester) async {
        final core = _Phase2FakeCore();
        await tester.pumpWidget(
          _wrapTestApp(
            const SingleChildScrollView(child: FamilyProfilesSettingsCard()),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Owner (active, id=1, no PIN) taps Edit on Owner -> no Kids Mode switch shown.
        await tester.tap(find.byKey(const Key('settings_profile_edit_1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('profile_editor_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('profile_editor_kids_switch')),
          findsNothing,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Active unlocked Owner tries to edit PIN-locked Alex (id=3) -> PIN prompt appears!
        await tester.tap(find.byKey(const Key('settings_profile_edit_3')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('profile_pin_dialog')), findsOneWidget);
        expect(find.byKey(const Key('profile_editor_dialog')), findsNothing);

        // Wrong PIN rejects opening the editor.
        for (final d in ['0', '0', '0', '0']) {
          await tester.tap(find.byKey(Key('pin_pad_$d')));
        }
        await tester.tap(find.byKey(const Key('profile_pin_submit_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('profile_pin_error')), findsOneWidget);
        expect(find.byKey(const Key('profile_editor_dialog')), findsNothing);

        // Correct PIN (2468) unlocks the editor dialog.
        for (final d in ['2', '4', '6', '8']) {
          await tester.tap(find.byKey(Key('pin_pad_$d')));
        }
        await tester.tap(find.byKey(const Key('profile_pin_submit_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('profile_editor_dialog')), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Trying to delete PIN-locked Alex (id=3) also requires Alex's PIN first!
        await tester.tap(find.byKey(const Key('settings_profile_delete_3')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('profile_pin_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('profile_delete_confirm_dialog')),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('profile_pin_cancel_btn')));
        await tester.pumpAndSettle();
        expect(core.profiles.any((p) => p.id == 3), isTrue);
      },
    );

    test(
      'Active profile routes continueWatchingProvider, libraryMediaProvider, and filteredLibraryMediaProvider to profile-scoped FFI',
      () async {
        final core = _Phase2FakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(core)],
        );
        addTearDown(container.dispose);

        // Unrestricted Owner uses legacy single-user queries.
        final ownerCw = await container.read(continueWatchingProvider.future);
        final ownerLib = await container.read(libraryMediaProvider(null).future);
        expect(ownerCw.single.title, 'Owner Movie');
        expect(ownerLib.single.title, 'Owner Movie');
        expect(core.listContinueWatchingCalls, 1);
        expect(core.listMediaCalls, 1);
        expect(core.listContinueWatchingForProfileCalls, isEmpty);
        expect(core.listMediaForProfileCalls, isEmpty);

        // Switching active profile to Kids (id=2) routes all 3 providers to profile-scoped queries!
        core.activeProfileId = 2;
        container.read(libraryRefreshTickProvider.notifier).bump();

        final kidsCw = await container.read(continueWatchingProvider.future);
        final kidsLib = await container.read(libraryMediaProvider(null).future);
        final kidsFiltered = await container.read(
          filteredLibraryMediaProvider(const FiraLibraryFilter()).future,
        );
        expect(kidsCw.single.title, 'Totoro');
        expect(kidsLib.single.title, 'Totoro');
        expect(kidsFiltered.single.title, 'Totoro');
        expect(core.listContinueWatchingForProfileCalls, [2]);
        expect(core.listMediaForProfileCalls, [2, 2]);
      },
    );
  });

  group('Deliverable 5: Cellular Data Guard Setting Key', () {
    test('parseCellularWarnEnabled defaults to true and parses false/0', () {
      expect(parseCellularWarnEnabled(null), isTrue);
      expect(parseCellularWarnEnabled(''), isTrue);
      expect(parseCellularWarnEnabled('true'), isTrue);
      expect(parseCellularWarnEnabled('1'), isTrue);
      expect(parseCellularWarnEnabled('false'), isFalse);
      expect(parseCellularWarnEnabled('0'), isFalse);
    });

    testWidgets(
      'PlaybackEngineSettingsCard toggles playback.cellular_warn_enabled via FiraCoreService',
      (tester) async {
        final core = _Phase2FakeCore();
        await tester.pumpWidget(
          _wrapTestApp(
            const SingleChildScrollView(child: PlaybackEngineSettingsCard()),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        final sw = find.byKey(const Key('settings_cellular_warn_switch'));
        expect(sw, findsOneWidget);
        expect(tester.widget<SwitchListTile>(sw).value, isTrue);

        await tester.ensureVisible(sw);
        await tester.tap(sw);
        await tester.pumpAndSettle();
        expect(core.settings[kCellularWarnEnabledSettingKey], 'false');
        expect(tester.widget<SwitchListTile>(sw).value, isFalse);

        await tester.tap(sw);
        await tester.pumpAndSettle();
        expect(core.settings[kCellularWarnEnabledSettingKey], 'true');
        expect(tester.widget<SwitchListTile>(sw).value, isTrue);
      },
    );
  });
}
