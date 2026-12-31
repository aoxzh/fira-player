// Reusable UI maintenance actions for full library rescan, orphan media purge,
// local Dart data cleanup, and 2-step confirmed full app data reset.
// Used directly by [StorageCacheSettingsCard] and standalone maintenance flows.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../bridge/fira_yt_download_rpc_ext.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../theme/theme_settings.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../downloads/offline_web_download_manager.dart';
import '../downloads/web_sniffer_store.dart';
import '../library/library_state.dart';
import '../nsfw/nsfw_online_store.dart';
import '../nsfw/nsfw_surfsave_store.dart';

/// Local Dart-side plugin/source data entries wiped during Clear All App Data.
const List<String> kLocalAppDataEntries = <String>[
  'fira_kazumi',
  'fira_nsfw_online',
  kOfflineWebDataDirName,
  'fira_iptv',
  'iptv',
  'fira_community_sources.json',
];

/// Deletes isolated Dart-side local data directories/files inside [supportDir]
/// (defaults to `getApplicationSupportDirectory()`).
Future<void> clearLocalDartAppData({
  Directory? supportDir,
  Future<Directory> Function()? supportDirProvider,
}) async {
  try {
    final base =
        supportDir ??
        await (supportDirProvider?.call() ?? getApplicationSupportDirectory());
    if (!base.existsSync()) return;
    for (final name in kLocalAppDataEntries) {
      final path = '${base.path}${Platform.pathSeparator}$name';
      final dir = Directory(path);
      if (dir.existsSync()) {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
        continue;
      }
      final file = File(path);
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } catch (_) {}
      }
    }
  } catch (_) {}
}

class _MaintenanceStrings {
  const _MaintenanceStrings(this.locale);

  final Locale? locale;

  String _loc({
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) => FiraLocaleText.resolve(
    locale,
    en: en,
    zhHans: zhHans,
    zhHant: zhHant,
    ja: ja,
  );

  String get cancel =>
      _loc(en: 'Cancel', zhHans: '取消', zhHant: '取消', ja: 'キャンセル');

  String get continueAction =>
      _loc(en: 'Continue', zhHans: '继续', zhHant: '繼續', ja: '続行');

  String get rescanStarted => _loc(
    en: 'Rescanning all media sources…',
    zhHans: '正在重新扫描全部媒体源…',
    zhHant: '正在重新掃描全部媒體來源…',
    ja: 'すべてのメディアソースを再スキャン中…',
  );

  String rescanSummary(int sources, int added, int updated, int cleaned) => _loc(
    en: 'Rescan complete: $sources sources, +$added added, $updated updated, $cleaned orphans removed',
    zhHans: '重扫完成：$sources 个源，新增 $added，更新 $updated，清理孤立条目 $cleaned',
    zhHant: '重掃完成：$sources 個來源，新增 $added，更新 $updated，清理孤立條目 $cleaned',
    ja: '再スキャン完了：$sources 件のソース、追加 $added、更新 $updated、孤立項目削除 $cleaned',
  );

  String rescanFailed(Object error) => _loc(
    en: 'Rescan failed: $error',
    zhHans: '重新扫描失败：$error',
    zhHant: '重新掃描失敗：$error',
    ja: '再スキャンに失敗しました：$error',
  );

  String purgeResult(int count) {
    if (count <= 0) {
      return _loc(
        en: 'Library is already clean — no orphaned items found',
        zhHans: '片库已同步，未发现孤立影片或失效记录',
        zhHant: '片庫已同步，未發現孤立影片或失效紀錄',
        ja: 'ライブラリは正常です。孤立した項目はありませんでした',
      );
    }
    return _loc(
      en: 'Cleaned $count orphaned library item(s)',
      zhHans: '已清理 $count 条已删源遗留的孤立影片记录',
      zhHant: '已清理 $count 筆已刪來源遺留的孤立影片紀錄',
      ja: '削除済みソースの孤立項目を $count 件クリーンアップしました',
    );
  }

  String purgeFailed(Object error) => _loc(
    en: 'Failed to clean orphaned items: $error',
    zhHans: '清理孤立条目失败：$error',
    zhHant: '清理孤立條目失敗：$error',
    ja: '孤立項目のクリーンアップに失敗しました：$error',
  );

  String get resetStep1Title => _loc(
    en: 'Clear all app data?',
    zhHans: '清除全部应用数据？',
    zhHant: '清除全部應用資料？',
    ja: 'すべてのアプリデータを消去しますか？',
  );

  String get resetStep1Body => _loc(
    en: 'This will erase all saved media sources, library entries, watch history, collections, settings, stored credentials, official plugin states, and local cache directories.\n\nYour original video files on disk or NAS will NEVER be deleted.',
    zhHans:
        '此操作将清空所有已添加的媒体源、片库索引、观影进度、自定义片单、应用设置、保存的凭据、官方插件状态与本地缓存目录。\n\n本机硬盘或 NAS 上的原始视频文件不会被删除。',
    zhHant:
        '此操作將清空所有已新增的媒體來源、片庫索引、觀影進度、自訂片單、應用設定、已儲存憑據、官方外掛狀態與本機快取目錄。\n\n本機硬碟或 NAS 上的原始影片檔案不會被刪除。',
    ja: '追加済みのメディアソース、ライブラリ索引、視聴履歴、コレクション、設定、保存済み認証情報、公式プラグイン状態、ローカルキャッシュがすべて消去されます。\n\nローカルドライブや NAS 上の元動画ファイルは削除されません。',
  );

  String get resetStep2Title => _loc(
    en: 'Final confirmation: Reset all app data',
    zhHans: '二次确认：彻底重置应用数据',
    zhHant: '二次確認：徹底重設應用資料',
    ja: '最終確認：アプリデータを完全に初期化',
  );

  String get resetStep2Body => _loc(
    en: 'All local library data and settings will be wiped immediately and cannot be undone. You can add fresh media sources right away without restarting.',
    zhHans: '所有本地片库数据与配置将被立即清空且无法撤销。重置完成后可直接重新添加媒体源，无需重启应用。',
    zhHant: '所有本機片庫資料與設定將立即清空且無法復原。重設完成後可直接重新新增媒體來源，無須重啟應用。',
    ja: 'すべてのローカルライブラリと設定が直ちに消去され、元に戻すことはできません。初期化後、再起動せずに新しいソースを追加できます。',
  );

  String get resetAckCheckboxLabel => _loc(
    en: 'I understand this cannot be undone',
    zhHans: '我了解此操作不可撤销',
    zhHant: '我了解此操作無法復原',
    ja: 'この操作は元に戻せないことを理解しました',
  );

  String get resetConfirmButton => _loc(
    en: 'Reset All Data',
    zhHans: '确认清除全部数据',
    zhHant: '確認清除全部資料',
    ja: 'すべて消去して初期化',
  );

  String resetSuccess({required bool compactCopy}) => compactCopy
      ? _loc(
          en: 'All app data cleared successfully',
          zhHans: '已清除全部应用数据',
          zhHant: '已清除全部應用程式資料',
          ja: 'すべてのアプリデータを消去しました',
        )
      : _loc(
          en: 'All app data has been cleared and reset',
          zhHans: '已清除全部应用数据并恢复初始状态',
          zhHant: '已清除全部應用資料並恢復初始狀態',
          ja: 'すべてのアプリデータを消去し、初期状態に戻しました',
        );

  String resetFailed(Object error) => _loc(
    en: 'Failed to clear app data: $error',
    zhHans: '清除应用数据失败：$error',
    zhHant: '清除應用資料失敗：$error',
    ja: 'アプリデータの消去に失敗しました：$error',
  );
}

void _showMaintenanceSnackBar(BuildContext context, String message) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Rescans all enabled media sources (forcing a fresh walk & orphan purge by
/// default), refreshes all library providers, and shows user feedback.
Future<({int sourcesScanned, int added, int updated, int orphansPurged})?>
runRescanAllSourcesWithFeedback(
  BuildContext context,
  WidgetRef ref, {
  bool force = true,
}) async {
  final strings = _MaintenanceStrings(Localizations.maybeLocaleOf(context));
  _showMaintenanceSnackBar(context, strings.rescanStarted);
  try {
    final result = await ref
        .read(firaCoreProvider)
        .rescanAllSources(force: force);
    invalidateAllLibraryProviders(ref);
    if (context.mounted) {
      _showMaintenanceSnackBar(
        context,
        strings.rescanSummary(
          result.sourcesScanned,
          result.added,
          result.updated,
          result.orphansPurged,
        ),
      );
    }
    return result;
  } catch (e) {
    if (context.mounted) {
      _showMaintenanceSnackBar(context, strings.rescanFailed(e));
    }
    return null;
  }
}

/// Purges any orphaned library items / dangling file rows left behind by
/// removed sources, refreshes all library providers, and shows user feedback.
Future<int?> runPurgeOrphanMediaWithFeedback(
  BuildContext context,
  WidgetRef ref, {
  Future<int> Function()? overridePurge,
}) async {
  final strings = _MaintenanceStrings(Localizations.maybeLocaleOf(context));
  try {
    final int count;
    if (overridePurge != null) {
      count = await overridePurge();
    } else {
      count = await ref.read(firaCoreProvider).purgeOrphanMedia();
    }
    invalidateAllLibraryProviders(ref);
    if (context.mounted) {
      _showMaintenanceSnackBar(context, strings.purgeResult(count));
    }
    return count;
  } catch (e) {
    if (context.mounted) {
      _showMaintenanceSnackBar(context, strings.purgeFailed(e));
    }
    return null;
  }
}

/// Presents a 2-step danger confirmation flow and, when confirmed:
/// 1. Calls `FiraCoreService.resetAllAppData()` (or `overrideReset` / command key)
///    to wipe SQLite, disk caches, active scans/downloads, and stored credentials;
/// 2. Optionally runs [clearCache] and deletes local Dart data directories
///    (`fira_kazumi`, `fira_nsfw_online`, `fira_iptv`, `iptv`) + Flutter image cache;
/// 3. Resets official modular plugin providers, theme & private vault state;
/// 4. Calls [invalidateAllLibraryProviders] so every screen immediately reflects
///    the clean state without restarting.
Future<bool> confirmAndResetAllAppData(
  BuildContext context,
  WidgetRef ref, {
  bool requireAckCheckbox = false,
  bool clearNsfwDownloadQueue = true,
  VoidCallback? onWipeStarted,
  Future<void> Function()? overrideReset,
  Future<int> Function()? clearCache,
  Future<Directory> Function()? supportDirProvider,
}) async {
  final strings = _MaintenanceStrings(Localizations.maybeLocaleOf(context));
  final colors = context.firaColors;

  final step1Confirmed = await showFiraAdaptiveDialog<bool>(
    context: context,
    builder: (dialogContext) => FiraAdaptiveDialog(
      key: const Key('settings_reset_data_step1_dialog'),
      title: Text(strings.resetStep1Title),
      content: Text(strings.resetStep1Body),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(strings.cancel),
        ),
        FilledButton(
          key: const Key('settings_reset_data_step1_continue_btn'),
          style: FilledButton.styleFrom(backgroundColor: colors.danger),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(strings.continueAction),
        ),
      ],
    ),
  );
  if (step1Confirmed != true || !context.mounted) {
    return false;
  }

  var acknowledged = !requireAckCheckbox;
  final step2Confirmed = await showFiraAdaptiveDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (ctx, setDlgState) => FiraAdaptiveDialog(
        key: const Key('settings_reset_data_step2_dialog'),
        title: Text(strings.resetStep2Title),
        content: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(strings.resetStep2Body),
              if (requireAckCheckbox) ...[
                const SizedBox(height: FiraSpacing.sm),
                CheckboxListTile(
                  key: const Key('settings_reset_data_confirm_checkbox'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: acknowledged,
                  onChanged: (v) => setDlgState(() => acknowledged = v ?? false),
                  title: Text(
                    strings.resetAckCheckboxLabel,
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            key: const Key('settings_reset_data_confirm_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: colors.onSurface,
            ),
            onPressed: acknowledged
                ? () => Navigator.of(dialogContext).pop(true)
                : null,
            child: Text(strings.resetConfirmButton),
          ),
        ],
      ),
    ),
  );
  if (step2Confirmed != true || !context.mounted) {
    return false;
  }

  onWipeStarted?.call();

  try {
    if (overrideReset != null) {
      await overrideReset();
    } else {
      if (clearCache != null) {
        await clearCache();
      }
      await ref.read(firaCoreProvider).resetAllAppData();
      if (clearNsfwDownloadQueue) {
        try {
          await ref
              .read(nsfwDownloadManagerProvider.notifier)
              .clearAllDownloads();
        } catch (_) {}
      }
      try {
        await ref
            .read(offlineWebDownloadManagerProvider.notifier)
            .clearAllDownloads(skipDisk: supportDirProvider != null);
      } catch (_) {}
      await clearLocalDartAppData(supportDirProvider: supportDirProvider);
      try {
        PaintingBinding.instance.imageCache
          ..clear()
          ..clearLiveImages();
      } catch (_) {}
    }

    // Reset official modular plugin states, vault lock, and appearance defaults.
    ref.read(nsfwVaultUnlockedProvider.notifier).lock();
    ref.read(offlineWebOriginCookieJarProvider).clear();
    ref.read(themeModeProvider.notifier).set(ThemeMode.dark);
    ref.read(oledBlackProvider.notifier).set(false);
    ref
      ..invalidate(officialOnlineAnimePluginProvider)
      ..invalidate(officialIptvPluginProvider)
      ..invalidate(officialYtDownloadPluginProvider)
      ..invalidate(officialNsfwPluginConfigProvider)
      ..invalidate(offlineWebOriginCookieJarProvider)
      ..invalidate(offlineWebSnifferStoreProvider)
      ..invalidate(offlineWebDownloadManagerProvider)
      ..invalidate(ytDownloadStatusProvider)
      ..invalidate(ytDownloadTasksProvider)
      ..invalidate(surfSaveStoreProvider)
      ..invalidate(nsfwOnlineLibraryProvider)
      ..invalidate(nsfwDownloadManagerProvider)
      ..invalidate(nsfwOnlineSearchHistoryProvider)
      ..invalidate(nsfwOnlineSourcesProvider)
      ..invalidate(nsfwOnlineSecretsProvider)
      ..invalidate(autoEnrichAfterScanProvider)
      ..invalidate(sharedScanIndexProvider)
      ..invalidate(offlineWifiOnlyProvider)
      ..invalidate(libraryGenresProvider)
      ..invalidate(filteredLibraryMediaProvider)
      ..invalidate(channelPluginsProvider);

    invalidateAllLibraryProviders(ref);

    if (context.mounted) {
      _showMaintenanceSnackBar(
        context,
        strings.resetSuccess(compactCopy: requireAckCheckbox),
      );
    }
    return true;
  } catch (e, st) {
    debugPrint('confirmAndResetAllAppData failed: $e\n$st');
    if (context.mounted) {
      _showMaintenanceSnackBar(context, strings.resetFailed(e));
    }
    return false;
  }
}
