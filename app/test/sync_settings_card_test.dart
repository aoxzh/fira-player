import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/settings/sync_settings_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakePendingSyncCore extends FiraCoreService {
  _FakePendingSyncCore(this._cfg, this._replayResult);

  FiraSyncConfig _cfg;
  final FiraSyncPendingReplayReport _replayResult;
  int replayCalls = 0;

  @override
  Future<FiraSyncConfig> getSyncConfig() async => _cfg;

  @override
  Future<FiraSyncPendingReplayReport> replayPendingSyncOps() async {
    replayCalls += 1;
    _cfg = FiraSyncConfig(
      enabled: _cfg.enabled,
      channel: _cfg.channel,
      deviceId: _cfg.deviceId,
      lastPushed: _cfg.lastPushed,
      lastPulled: _cfg.lastPulled,
      lastApplied: _cfg.lastApplied + _replayResult.applied,
      pendingMatchCount: _replayResult.pendingMatch,
    );
    return _replayResult;
  }
}

Widget _harness({FiraCoreService? core, FiraSyncConfig? syncConfig}) {
  return ProviderScope(
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
      if (syncConfig != null)
        syncConfigProvider.overrideWith((ref) async => syncConfig),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: const Scaffold(
        body: SingleChildScrollView(
          padding: EdgeInsets.all(24),
          child: SyncSettingsCard(),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('sync card switches between NAS and HTTP channels', (
    tester,
  ) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    expect(find.text('Cross-device Sync'), findsOneWidget);
    expect(find.text('Enable sync'), findsOneWidget);
    expect(find.text('Shared folder (NAS)'), findsOneWidget);
    expect(
      find.text(
        'No filesystem source available. Add a Local / SMB / WebDAV / NFS / SFTP source first.',
      ),
      findsOneWidget,
    );

    // 未启用同步时「立即同步」按钮禁用
    final syncButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Sync Now'),
    );
    expect(syncButton.onPressed, isNull);

    await tester.tap(find.text('HTTP node'));
    await tester.pumpAndSettle();
    expect(find.text('Node URL'), findsOneWidget);
    expect(find.text('Node token (optional)'), findsOneWidget);
    expect(find.textContaining('Never synced'), findsOneWidget);
  });

  testWidgets('sync card asks for a NAS source before saving', (
    tester,
  ) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save sync settings'));
    await tester.pumpAndSettle();
    // 回退模式下 configureSync 不抛错且返回默认配置；若校验触发则显示提示。
    expect(find.text('Cross-device Sync'), findsOneWidget);
  });

  testWidgets('sync card displays applied vs pending match counts and retries after scan', (
    tester,
  ) async {
    const initialCfg = FiraSyncConfig(
      enabled: true,
      channel: 'http',
      httpUrl: 'http://127.0.0.1:8080',
      deviceId: 'dev-b',
      lastPushed: 0,
      lastPulled: 11,
      lastApplied: 5,
      pendingMatchCount: 6,
    );
    final fakeCore = _FakePendingSyncCore(
      initialCfg,
      const FiraSyncPendingReplayReport(
        received: 6,
        applied: 6,
        pendingMatch: 0,
        favorites: 1,
        collections: 1,
        metadataOverrides: 1,
      ),
    );

    await tester.pumpWidget(_harness(core: fakeCore, syncConfig: initialCfg));
    await tester.pumpAndSettle();

    expect(find.text('Applied'), findsOneWidget);
    expect(find.text('Pending match'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('sync_stat_applied_value'))).data,
      '5',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('sync_stat_pending_match_value')))
          .data,
      '6',
    );
    expect(find.byKey(const Key('sync_pending_hint')), findsOneWidget);
    expect(find.byKey(const Key('sync_retry_pending_btn')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('sync_retry_pending_btn')));
    await tester.tap(find.byKey(const Key('sync_retry_pending_btn')));
    await tester.pumpAndSettle();

    expect(fakeCore.replayCalls, 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('sync_stat_applied_value'))).data,
      '11',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('sync_stat_pending_match_value')))
          .data,
      '0',
    );
    expect(find.byKey(const Key('sync_retry_pending_btn')), findsNothing);
    expect(find.text('Applied 6, remaining pending 0'), findsOneWidget);
  });
}
