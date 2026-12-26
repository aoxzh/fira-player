// Reusable UI maintenance actions for full library rescan, orphan media purge,
// and 2-step confirmed full app data reset.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../theme/theme.dart';
import '../../theme/theme_settings.dart';
import '../library/library_state.dart';
import '../nsfw/nsfw_online_store.dart';
import '../nsfw/nsfw_surfsave_store.dart';

enum _MaintenanceLocale { en, zhHans, zhHant, ja }

_MaintenanceLocale _resolveMaintenanceLocale(BuildContext context) {
  final locale = Localizations.maybeLocaleOf(context);
  if (locale == null) return _MaintenanceLocale.en;
  switch (locale.languageCode) {
    case 'ja':
      return _MaintenanceLocale.ja;
    case 'zh':
      final script = locale.scriptCode?.toLowerCase();
      final country = locale.countryCode?.toUpperCase();
      if (script == 'hant' ||
          country == 'TW' ||
          country == 'HK' ||
          country == 'MO') {
        return _MaintenanceLocale.zhHant;
      }
      return _MaintenanceLocale.zhHans;
    default:
      return _MaintenanceLocale.en;
  }
}

class _MaintenanceStrings {
  const _MaintenanceStrings(this.locale);

  final _MaintenanceLocale locale;

  String get cancel => switch (locale) {
    _MaintenanceLocale.zhHans => '取消',
    _MaintenanceLocale.zhHant => '取消',
    _MaintenanceLocale.ja => 'キャンセル',
    _MaintenanceLocale.en => 'Cancel',
  };

  String get continueAction => switch (locale) {
    _MaintenanceLocale.zhHans => '继续',
    _MaintenanceLocale.zhHant => '繼續',
    _MaintenanceLocale.ja => '続行',
    _MaintenanceLocale.en => 'Continue',
  };

  String get rescanStarted => switch (locale) {
    _MaintenanceLocale.zhHans => '正在重新扫描全部媒体源…',
    _MaintenanceLocale.zhHant => '正在重新掃描全部媒體來源…',
    _MaintenanceLocale.ja => 'すべてのメディアソースを再スキャン中…',
    _MaintenanceLocale.en => 'Rescanning all media sources…',
  };

  String rescanSummary(int sources, int added, int updated, int cleaned) =>
      switch (locale) {
        _MaintenanceLocale.zhHans =>
          '重扫完成：$sources 个源，新增 $added，更新 $updated，清理孤立条目 $cleaned',
        _MaintenanceLocale.zhHant =>
          '重掃完成：$sources 個來源，新增 $added，更新 $updated，清理孤立條目 $cleaned',
        _MaintenanceLocale.ja =>
          '再スキャン完了：$sources 件のソース、追加 $added、更新 $updated、孤立項目削除 $cleaned',
        _MaintenanceLocale.en =>
          'Rescan complete: $sources sources, +$added added, $updated updated, $cleaned orphans removed',
      };

  String rescanFailed(Object error) => switch (locale) {
    _MaintenanceLocale.zhHans => '重新扫描失败：$error',
    _MaintenanceLocale.zhHant => '重新掃描失敗：$error',
    _MaintenanceLocale.ja => '再スキャンに失敗しました：$error',
    _MaintenanceLocale.en => 'Rescan failed: $error',
  };

  String purgeResult(int count) {
    if (count <= 0) {
      return switch (locale) {
        _MaintenanceLocale.zhHans => '片库已同步，未发现孤立影片或失效记录',
        _MaintenanceLocale.zhHant => '片庫已同步，未發現孤立影片或失效紀錄',
        _MaintenanceLocale.ja => 'ライブラリは正常です。孤立した項目はありませんでした',
        _MaintenanceLocale.en =>
          'Library is already clean — no orphaned items found',
      };
    }
    return switch (locale) {
      _MaintenanceLocale.zhHans => '已清理 $count 条已删源遗留的孤立影片记录',
      _MaintenanceLocale.zhHant => '已清理 $count 筆已刪來源遺留的孤立影片紀錄',
      _MaintenanceLocale.ja => '削除済みソースの孤立項目を $count 件クリーンアップしました',
      _MaintenanceLocale.en => 'Cleaned $count orphaned library item(s)',
    };
  }

  String purgeFailed(Object error) => switch (locale) {
    _MaintenanceLocale.zhHans => '清理孤立条目失败：$error',
    _MaintenanceLocale.zhHant => '清理孤立條目失敗：$error',
    _MaintenanceLocale.ja => '孤立項目のクリーンアップに失敗しました：$error',
    _MaintenanceLocale.en => 'Failed to clean orphaned items: $error',
  };

  String get resetStep1Title => switch (locale) {
    _MaintenanceLocale.zhHans => '清除全部应用数据？',
    _MaintenanceLocale.zhHant => '清除全部應用資料？',
    _MaintenanceLocale.ja => 'すべてのアプリデータを消去しますか？',
    _MaintenanceLocale.en => 'Clear all app data?',
  };

  String get resetStep1Body => switch (locale) {
    _MaintenanceLocale.zhHans =>
      '此操作将清空所有已添加的媒体源、片库索引、观影进度、自定义片单、应用设置、保存的凭据、官方插件状态与本地缓存目录。\n\n本机硬盘或 NAS 上的原始视频文件不会被删除。',
    _MaintenanceLocale.zhHant =>
      '此操作將清空所有已新增的媒體來源、片庫索引、觀影進度、自訂片單、應用設定、已儲存憑據、官方外掛狀態與本機快取目錄。\n\n本機硬碟或 NAS 上的原始影片檔案不會被刪除。',
    _MaintenanceLocale.ja =>
      '追加済みのメディアソース、ライブラリ索引、視聴履歴、コレクション、設定、保存済み認証情報、公式プラグイン状態、ローカルキャッシュがすべて消去されます。\n\nローカルドライブや NAS 上の元動画ファイルは削除されません。',
    _MaintenanceLocale.en =>
      'This will erase all saved media sources, library entries, watch history, collections, settings, stored credentials, official plugin states, and local cache directories.\n\nYour original video files on disk or NAS will NEVER be deleted.',
  };

  String get resetStep2Title => switch (locale) {
    _MaintenanceLocale.zhHans => '二次确认：彻底重置应用数据',
    _MaintenanceLocale.zhHant => '二次確認：徹底重設應用資料',
    _MaintenanceLocale.ja => '最終確認：アプリデータを完全に初期化',
    _MaintenanceLocale.en => 'Final confirmation: Reset all app data',
  };

  String get resetStep2Body => switch (locale) {
    _MaintenanceLocale.zhHans =>
      '所有本地片库数据与配置将被立即清空且无法撤销。重置完成后可直接重新添加媒体源，无需重启应用。',
    _MaintenanceLocale.zhHant =>
      '所有本機片庫資料與設定將立即清空且無法復原。重設完成後可直接重新新增媒體來源，無須重啟應用。',
    _MaintenanceLocale.ja =>
      'すべてのローカルライブラリと設定が直ちに消去され、元に戻すことはできません。初期化後、再起動せずに新しいソースを追加できます。',
    _MaintenanceLocale.en =>
      'All local library data and settings will be wiped immediately and cannot be undone. You can add fresh media sources right away without restarting.',
  };

  String get resetConfirmButton => switch (locale) {
    _MaintenanceLocale.zhHans => '确认清除全部数据',
    _MaintenanceLocale.zhHant => '確認清除全部資料',
    _MaintenanceLocale.ja => 'すべて消去して初期化',
    _MaintenanceLocale.en => 'Reset All Data',
  };

  String get resetSuccess => switch (locale) {
    _MaintenanceLocale.zhHans => '已清除全部应用数据并恢复初始状态',
    _MaintenanceLocale.zhHant => '已清除全部應用資料並恢復初始狀態',
    _MaintenanceLocale.ja => 'すべてのアプリデータを消去し、初期状態に戻しました',
    _MaintenanceLocale.en => 'All app data has been cleared and reset',
  };

  String resetFailed(Object error) => switch (locale) {
    _MaintenanceLocale.zhHans => '清除应用数据失败：$error',
    _MaintenanceLocale.zhHant => '清除應用資料失敗：$error',
    _MaintenanceLocale.ja => 'アプリデータの消去に失敗しました：$error',
    _MaintenanceLocale.en => 'Failed to clear app data: $error',
  };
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
  final strings = _MaintenanceStrings(_resolveMaintenanceLocale(context));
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
  WidgetRef ref,
) async {
  final strings = _MaintenanceStrings(_resolveMaintenanceLocale(context));
  try {
    final count = await ref.read(firaCoreProvider).purgeOrphanMedia();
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
/// 1. Calls `FiraCoreService.resetAllAppData()` to wipe SQLite, disk caches,
///    active scans/downloads, and stored credentials;
/// 2. Deletes local Dart data directories (`fira_kazumi`, `fira_nsfw_online`,
///    `fira_iptv`, `iptv`) and clears Flutter's image cache;
/// 3. Resets official modular plugin providers, theme & private vault state;
/// 4. Calls [invalidateAllLibraryProviders] so every screen immediately reflects
///    the clean state without restarting.
Future<bool> confirmAndResetAllAppData(
  BuildContext context,
  WidgetRef ref, {
  @visibleForTesting Future<Directory> Function()? supportDirProvider,
}) async {
  final strings = _MaintenanceStrings(_resolveMaintenanceLocale(context));
  final colors = context.firaColors;

  final step1Confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(
        Icons.delete_sweep_outlined,
        color: colors.danger,
        size: 28,
      ),
      title: Text(strings.resetStep1Title),
      content: Text(strings.resetStep1Body),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(strings.cancel),
        ),
        FilledButton.tonal(
          style: FilledButton.styleFrom(
            foregroundColor: colors.danger,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(strings.continueAction),
        ),
      ],
    ),
  );
  if (step1Confirmed != true || !context.mounted) {
    return false;
  }

  final step2Confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(
        Icons.warning_amber_rounded,
        color: colors.danger,
        size: 30,
      ),
      title: Text(strings.resetStep2Title),
      content: Text(strings.resetStep2Body),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(strings.cancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.danger,
            foregroundColor: colors.onSurface,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(strings.resetConfirmButton),
        ),
      ],
    ),
  );
  if (step2Confirmed != true || !context.mounted) {
    return false;
  }

  try {
    await ref.read(firaCoreProvider).resetAllAppData();
    await ref.read(nsfwDownloadManagerProvider.notifier).clearAllDownloads();
    await _deleteLocalDartDataDirs(supportDirProvider: supportDirProvider);
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();

    // Reset official modular plugin states, vault lock, and appearance defaults.
    ref.read(nsfwVaultUnlockedProvider.notifier).lock();
    ref.read(themeModeProvider.notifier).set(ThemeMode.dark);
    ref.read(oledBlackProvider.notifier).set(false);
    ref
      ..invalidate(officialOnlineAnimePluginProvider)
      ..invalidate(officialIptvPluginProvider)
      ..invalidate(officialNsfwPluginConfigProvider)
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
      _showMaintenanceSnackBar(context, strings.resetSuccess);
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

Future<void> _deleteLocalDartDataDirs({
  Future<Directory> Function()? supportDirProvider,
}) async {
  Directory? root;
  try {
    root = await (supportDirProvider?.call() ?? getApplicationSupportDirectory());
  } catch (_) {
    return;
  }
  const dirNames = <String>[
    'fira_kazumi',
    'fira_nsfw_online',
    'fira_iptv',
    'iptv',
  ];
  for (final name in dirNames) {
    try {
      final dir = Directory('${root.path}${Platform.pathSeparator}$name');
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    } catch (_) {}
  }
  try {
    final consentFile = File(
      '${root.path}${Platform.pathSeparator}fira_community_sources.json',
    );
    if (consentFile.existsSync()) {
      consentFile.deleteSync();
    }
  } catch (_) {}
}
