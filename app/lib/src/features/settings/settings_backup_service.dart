// GAP-07b: Versioned JSON Settings Backup & Restore service (Plezy parity).
//
// Security invariant:
// - Strict non-secret allowlist + explicit secret denylist (defense-in-depth).
// - API keys, tokens, cookies, passwords, vault PIN hashes, and keychain
//   credentials are NEVER exported and NEVER imported, even if crafted into a
//   backup JSON payload.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../layout/tv_focus.dart';
import '../../platform/desktop_tray/desktop_tray_settings.dart';
import '../../theme/theme_settings.dart';
import '../home/home_shelves_sheet.dart';
import '../library/collections_page.dart';
import '../library/downloads_page.dart';
import '../library/library_facets.dart';
import '../library/library_state.dart';
import '../player/bluray_runtime.dart';
import '../player/player_engine.dart';
import '../player/player_subtitle_nav.dart';
import '../player/player_video_dsp.dart';
import '../player/subtitle_style_sheet.dart';
import 'app_updater.dart';
import 'auto_sync_controller.dart';
import 'scraper_providers_section.dart';
import 'storage_cache_card.dart';

/// Current JSON backup schema version.
const int kSettingsBackupSchemaVersion = 1;

/// Persisted allowlist keys for appearance & runtime state.
abstract final class SettingsBackupKeys {
  static const String themeMode = 'theme.mode';
  static const String themeOledBlack = 'theme.oled_black';
  static const String locale = 'locale';
  static const String uiProfile = 'ui_profile';

  static const String playerEngineSettings = 'player.engine_settings';
  static const String playerSubtitleStyle = 'player.subtitle_style';
  static const String playerSubtitleEncoding = kSubtitleEncodingSettingKey;
  static const String playerSubtitleEncodingLegacy = 'player.subtitle_encoding';
  static const String playerVideoEq = kPlayerVideoEqSettingKey;
  static const String playerCustomHotkeys = 'player.custom_hotkeys';
  static const String playerGesturePrefs = 'player.gesture_prefs';
  static const String playerMouseBindings = 'player.mouse_bindings';
  static const String playerBlurayMenuSettings = 'player.bluray_menu_settings';

  static const String enrichAutoAfterScan = 'enrich.auto_after_scan';
  static const String scannerSharedIndex = 'scanner.shared_index';
}

/// Logical categories presented for selective restore checkboxes.
enum SettingsBackupCategory {
  appearance,
  playbackEngine,
  hotkeysAndGestures,
  homeAndLibrary,
}

/// Explicit secret/credential fragments that MUST NEVER be exported or imported.
const List<String> _kDeniedSecretFragments = <String>[
  'secret',
  'token',
  'password',
  'passwd',
  'pwd',
  'api_key',
  'apikey',
  'keychain',
  'cookie',
  'credential',
  'pin',
  'hash',
  'auth',
  'bearer',
  'private',
  'nsfw',
  'tmdb',
  'bangumi',
  'trakt',
  'simkl',
  'anilist',
  'fanart_api_key',
  'tvdb_api_key',
  'tvdb_pin',
  'omdb_api_key',
  'opensubtitles',
  'dandanplay',
  'ai_translator',
  '__fira_cmd__',
];

/// Exact secret keys explicitly denied from plaintext backup export/import.
const Set<String> _kDeniedExactKeys = <String>{
  ...ScraperProviderSettingKeys.allSecretKeys,
};

/// Exact keys permitted by the strict non-secret allowlist.
const Set<String> _kAllowedExactKeys = <String>{
  SettingsBackupKeys.themeMode,
  SettingsBackupKeys.themeOledBlack,
  SettingsBackupKeys.locale,
  SettingsBackupKeys.uiProfile,
  SettingsBackupKeys.playerEngineSettings,
  SettingsBackupKeys.playerSubtitleStyle,
  SettingsBackupKeys.playerSubtitleEncoding,
  SettingsBackupKeys.playerSubtitleEncodingLegacy,
  SettingsBackupKeys.playerVideoEq,
  SettingsBackupKeys.playerCustomHotkeys,
  SettingsBackupKeys.playerGesturePrefs,
  SettingsBackupKeys.playerMouseBindings,
  SettingsBackupKeys.playerBlurayMenuSettings,
  kPlaybackCacheEnabledKey,
  kPlaybackCacheMaxGbKey,
  homeShelvesConfigSettingKey,
  kCollectionsOrderSettingKey,
  kLibrarySmartCollectionsSettingKey,
  kOfficialOnlineAnimePluginSettingKey,
  kOfficialIptvPluginSettingKey,
  OfflineWifiOnlyNotifier.settingKey,
  SettingsBackupKeys.enrichAutoAfterScan,
  SettingsBackupKeys.scannerSharedIndex,
  AutoSyncController.settingKey,
  DesktopTraySettingKeys.trayEnabled,
  DesktopTraySettingKeys.closeToTray,
};

/// Key prefixes permitted by the strict non-secret allowlist.
const List<String> _kAllowedKeyPrefixes = <String>[
  'theme.',
  'library.',
  'collections.',
  'series_skip.',
  'offline.auto_',
  'bluray.',
  'desktop_tray.',
  'desktop.tray.',
];

/// Ordered list of known allowlisted keys read from [FiraCoreService] on export.
const List<String> kSettingsBackupKnownCoreKeys = <String>[
  // Appearance & desktop
  SettingsBackupKeys.themeMode,
  SettingsBackupKeys.themeOledBlack,
  SettingsBackupKeys.locale,
  SettingsBackupKeys.uiProfile,
  DesktopTraySettingKeys.trayEnabled,
  DesktopTraySettingKeys.closeToTray,
  // Playback engine, subtitle, Video DSP & Blu-ray
  SettingsBackupKeys.playerEngineSettings,
  SettingsBackupKeys.playerSubtitleStyle,
  SettingsBackupKeys.playerSubtitleEncoding,
  SettingsBackupKeys.playerSubtitleEncodingLegacy,
  SettingsBackupKeys.playerVideoEq,
  SettingsBackupKeys.playerBlurayMenuSettings,
  kPlaybackCacheEnabledKey,
  kPlaybackCacheMaxGbKey,
  // Hotkeys, gestures & mouse bindings
  SettingsBackupKeys.playerCustomHotkeys,
  SettingsBackupKeys.playerGesturePrefs,
  SettingsBackupKeys.playerMouseBindings,
  // Home, collections & library
  homeShelvesConfigSettingKey,
  kCollectionsOrderSettingKey,
  kLibrarySmartCollectionsSettingKey,
  librarySortBySettingKey,
  libraryKindSettingKey,
  libraryViewModeSettingKey,
  libraryQuickFiltersSettingKey,
  LibraryGridDensityNotifier.settingKey,
  kOfficialOnlineAnimePluginSettingKey,
  kOfficialIptvPluginSettingKey,
  OfflineAutoDownloadCountNotifier.settingKey,
  OfflineAutoCleanWatchedNotifier.settingKey,
  OfflineWifiOnlyNotifier.settingKey,
  SettingsBackupKeys.enrichAutoAfterScan,
  SettingsBackupKeys.scannerSharedIndex,
  AutoSyncController.settingKey,
];

/// Returns true if [key] looks like a secret, credential, token, PIN, or command.
bool isSecretSettingsKey(String key) {
  final normalized = key.trim().toLowerCase();
  if (normalized.isEmpty) return true;
  if (_kDeniedExactKeys.contains(normalized)) return true;
  for (final frag in _kDeniedSecretFragments) {
    if (normalized.contains(frag)) return true;
  }
  return false;
}

/// Returns true iff [key] is in the strict non-secret backup allowlist and does
/// NOT match any secret denylist rule.
bool isSettingsBackupKeyAllowed(String key) {
  final trimmed = key.trim();
  if (trimmed.isEmpty || isSecretSettingsKey(trimmed)) return false;
  if (_kAllowedExactKeys.contains(trimmed)) return true;
  for (final prefix in _kAllowedKeyPrefixes) {
    if (trimmed.startsWith(prefix) && trimmed.length > prefix.length) {
      return true;
    }
  }
  return false;
}

/// Maps an allowlisted backup key to its UI category checkbox.
SettingsBackupCategory categoryForBackupKey(String key) {
  final k = key.trim();
  if (k.startsWith('theme.') ||
      k == SettingsBackupKeys.locale ||
      k == SettingsBackupKeys.uiProfile ||
      k.startsWith('desktop_tray.') ||
      k.startsWith('desktop.tray.') ||
      k == DesktopTraySettingKeys.closeToTray) {
    return SettingsBackupCategory.appearance;
  }
  if (k == SettingsBackupKeys.playerCustomHotkeys ||
      k == SettingsBackupKeys.playerGesturePrefs ||
      k == SettingsBackupKeys.playerMouseBindings) {
    return SettingsBackupCategory.hotkeysAndGestures;
  }
  if (k == SettingsBackupKeys.playerEngineSettings ||
      k == SettingsBackupKeys.playerSubtitleStyle ||
      k == SettingsBackupKeys.playerSubtitleEncoding ||
      k == SettingsBackupKeys.playerSubtitleEncodingLegacy ||
      k == SettingsBackupKeys.playerVideoEq ||
      k == SettingsBackupKeys.playerBlurayMenuSettings ||
      k.startsWith('series_skip.') ||
      k.startsWith('bluray.') ||
      k == kPlaybackCacheEnabledKey ||
      k == kPlaybackCacheMaxGbKey) {
    return SettingsBackupCategory.playbackEngine;
  }
  return SettingsBackupCategory.homeAndLibrary;
}

/// Filters an arbitrary key-value map through the strict non-secret allowlist.
Map<String, String> filterAllowlistedSettings(Map<String, String> source) {
  final out = <String, String>{};
  final keys = source.keys.where(isSettingsBackupKeyAllowed).toList()..sort();
  for (final key in keys) {
    out[key] = source[key]!;
  }
  return out;
}

/// Formats a [Locale] into a stable portable tag (`zh`, `zh_Hant`, `en`, `ja`).
String serializeBackupLocale(Locale locale) {
  if (locale.languageCode == 'zh' &&
      (locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK')) {
    return 'zh_Hant';
  }
  return locale.languageCode;
}

/// Parses a serialized backup locale tag back into a supported [Locale].
Locale? parseBackupLocale(String raw) {
  final clean = raw.trim().replaceAll('-', '_');
  if (clean.isEmpty) return null;
  final lower = clean.toLowerCase();
  if (lower == 'zh_hant' || lower == 'zh_tw' || lower == 'zh_hk') {
    return kTraditionalChineseLocale;
  }
  if (lower == 'zh' || lower == 'zh_hans' || lower == 'zh_cn') {
    return const Locale('zh');
  }
  if (lower.startsWith('ja')) return const Locale('ja');
  if (lower.startsWith('en')) return const Locale('en');
  return null;
}

/// Live in-memory Riverpod settings snapshot used during export & diffing.
@immutable
class SettingsBackupRuntimeState {
  const SettingsBackupRuntimeState({
    this.themeMode,
    this.oledBlack,
    this.locale,
    this.uiProfileOverride,
    this.hasUiProfileOverride = false,
    this.subtitleStyle,
  });

  factory SettingsBackupRuntimeState.fromRef(WidgetRef ref) {
    return SettingsBackupRuntimeState(
      themeMode: ref.read(themeModeProvider),
      oledBlack: ref.read(oledBlackProvider),
      locale: ref.read(localeProvider),
      uiProfileOverride: ref.read(uiProfileOverrideProvider),
      hasUiProfileOverride: true,
      subtitleStyle: ref.read(subtitleStyleConfigProvider),
    );
  }

  final ThemeMode? themeMode;
  final bool? oledBlack;
  final Locale? locale;
  final UiProfile? uiProfileOverride;
  final bool hasUiProfileOverride;
  final SubtitleStyleConfig? subtitleStyle;

  Map<String, String> toSettingsMap() {
    final map = <String, String>{};
    if (themeMode != null) {
      map[SettingsBackupKeys.themeMode] = themeMode!.name;
    }
    if (oledBlack != null) {
      map[SettingsBackupKeys.themeOledBlack] = oledBlack! ? 'true' : 'false';
    }
    if (locale != null) {
      map[SettingsBackupKeys.locale] = serializeBackupLocale(locale!);
    }
    if (hasUiProfileOverride) {
      map[SettingsBackupKeys.uiProfile] = uiProfileOverride?.name ?? 'auto';
    }
    if (subtitleStyle != null) {
      map[SettingsBackupKeys.playerSubtitleStyle] = jsonEncode(
        subtitleStyle!.toJson(),
      );
    }
    return map;
  }
}

/// Typed validation error thrown when parsing a malformed/unsupported backup.
enum SettingsBackupParseErrorCode {
  invalidJson,
  invalidRootObject,
  missingSchemaVersion,
  unsupportedSchemaVersion,
  invalidSettingsMap,
}

class SettingsBackupParseException implements Exception {
  const SettingsBackupParseException(this.code, this.detail);

  final SettingsBackupParseErrorCode code;
  final String detail;

  @override
  String toString() => 'SettingsBackupParseException($code: $detail)';
}

/// Versioned JSON payload produced by export and consumed by diff/import.
@immutable
class SettingsBackupPayload {
  const SettingsBackupPayload({
    required this.schemaVersion,
    required this.appVersion,
    required this.exportedAt,
    required this.settings,
    this.skippedKeys = const <String>[],
  });

  final int schemaVersion;
  final String appVersion;
  final DateTime exportedAt;
  final Map<String, String> settings;

  /// Keys present in an imported JSON file that were stripped by the strict
  /// non-secret allowlist (e.g. secrets, API keys, tokens, or unknown keys).
  final List<String> skippedKeys;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schemaVersion': schemaVersion,
    'appVersion': appVersion,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    'settings': Map<String, String>.fromEntries(
      settings.entries.where((e) => isSettingsBackupKeyAllowed(e.key)).toList()
        ..sort((a, b) => a.key.compareTo(b.key)),
    ),
  };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());
}

/// Single key diff row for pre-import preview.
@immutable
class SettingsBackupDiffEntry {
  const SettingsBackupDiffEntry({
    required this.key,
    required this.category,
    required this.currentValue,
    required this.incomingValue,
  });

  final String key;
  final SettingsBackupCategory category;
  final String? currentValue;
  final String incomingValue;

  bool get isChanged => currentValue != incomingValue;
}

/// Pre-import diff summary comparing incoming backup payload vs current state.
@immutable
class SettingsBackupDiff {
  const SettingsBackupDiff({
    required this.payload,
    required this.entries,
  });

  final SettingsBackupPayload payload;
  final List<SettingsBackupDiffEntry> entries;

  List<String> get skippedKeys => payload.skippedKeys;

  int get totalCount => entries.length;
  int get changedCount => entries.where((e) => e.isChanged).length;
  int get unchangedCount => entries.where((e) => !e.isChanged).length;

  List<SettingsBackupDiffEntry> entriesForCategory(
    SettingsBackupCategory category,
  ) => entries.where((e) => e.category == category).toList(growable: false);

  Set<SettingsBackupCategory> get presentCategories =>
      entries.map((e) => e.category).toSet();

  List<SettingsBackupDiffEntry> selectedEntries(
    Set<SettingsBackupCategory> selectedCategories,
  ) => entries
      .where((e) => selectedCategories.contains(e.category))
      .toList(growable: false);

  int changedCountFor(Set<SettingsBackupCategory> selectedCategories) =>
      selectedEntries(selectedCategories).where((e) => e.isChanged).length;
}

/// Result summary returned after atomic settings restore completes.
@immutable
class SettingsBackupRestoreResult {
  const SettingsBackupRestoreResult({
    required this.restoredKeys,
    required this.skippedSecretOrUnknownKeys,
  });

  final List<String> restoredKeys;
  final List<String> skippedSecretOrUnknownKeys;

  int get restoredCount => restoredKeys.length;
}

/// Parses and validates a versioned JSON settings backup string.
///
/// Any secret or non-allowlisted key in `"settings"` is dropped and recorded in
/// [SettingsBackupPayload.skippedKeys] so it can NEVER be imported.
SettingsBackupPayload parseSettingsBackupJson(String rawJson) {
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException catch (e) {
    throw SettingsBackupParseException(
      SettingsBackupParseErrorCode.invalidJson,
      e.message,
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw const SettingsBackupParseException(
      SettingsBackupParseErrorCode.invalidRootObject,
      'Backup root must be a JSON object.',
    );
  }

  final rawVersion = decoded['schemaVersion'];
  if (rawVersion is! int) {
    throw const SettingsBackupParseException(
      SettingsBackupParseErrorCode.missingSchemaVersion,
      'Missing or non-integer schemaVersion.',
    );
  }
  if (rawVersion < 1 || rawVersion > kSettingsBackupSchemaVersion) {
    throw SettingsBackupParseException(
      SettingsBackupParseErrorCode.unsupportedSchemaVersion,
      'Unsupported schemaVersion: $rawVersion (max $kSettingsBackupSchemaVersion).',
    );
  }

  final rawSettings = decoded['settings'];
  if (rawSettings is! Map) {
    throw const SettingsBackupParseException(
      SettingsBackupParseErrorCode.invalidSettingsMap,
      'Missing or invalid "settings" map.',
    );
  }

  final appVersion = decoded['appVersion'] is String &&
          (decoded['appVersion'] as String).trim().isNotEmpty
      ? (decoded['appVersion'] as String).trim()
      : 'unknown';
  final exportedAtRaw = decoded['exportedAt'];
  final exportedAt = exportedAtRaw is String
      ? (DateTime.tryParse(exportedAtRaw)?.toUtc() ?? DateTime.now().toUtc())
      : DateTime.now().toUtc();

  final allowed = <String, String>{};
  final skipped = <String>[];
  for (final entry in rawSettings.entries) {
    final key = '${entry.key}'.trim();
    if (!isSettingsBackupKeyAllowed(key)) {
      if (key.isNotEmpty) skipped.add(key);
      continue;
    }
    final val = entry.value;
    if (val == null) continue;
    final serialized = switch (val) {
      final String s => s,
      final bool b => b ? 'true' : 'false',
      final num n => '$n',
      final Map<dynamic, dynamic> m => jsonEncode(m),
      final List<dynamic> l => jsonEncode(l),
      _ => '$val',
    };
    allowed[key] = serialized;
  }
  skipped.sort();

  return SettingsBackupPayload(
    schemaVersion: rawVersion,
    appVersion: appVersion,
    exportedAt: exportedAt,
    settings: allowed,
    skippedKeys: skipped,
  );
}

/// Reads current non-secret settings from [core] and optional [runtimeState],
/// returning a versioned [SettingsBackupPayload].
Future<SettingsBackupPayload> exportSettingsBackup({
  required FiraCoreService core,
  SettingsBackupRuntimeState? runtimeState,
  Iterable<String> extraCandidateKeys = const <String>[],
  String appVersion = kFiraAppVersion,
  DateTime? now,
}) async {
  final settings = <String, String>{};
  final candidateKeys = <String>{
    ...kSettingsBackupKnownCoreKeys,
    ...extraCandidateKeys,
  };

  // Discover dynamic per-series / per-collection keys via allowlisted zero-FRB prefix query.
  for (final dynamicPrefix in const <String>[
    'series_skip.',
    'collections.item_order.',
  ]) {
    try {
      final rawList = await core.getSetting(
        '__fira_query__:setting:list_prefix:$dynamicPrefix',
      );
      if (rawList != null && rawList.trim().isNotEmpty) {
        final decoded = jsonDecode(rawList);
        if (decoded is List) {
          for (final entry in decoded) {
            final k = entry.toString().trim();
            if (k.startsWith(dynamicPrefix) && isSettingsBackupKeyAllowed(k)) {
              candidateKeys.add(k);
            }
          }
        }
      }
    } catch (_) {}
  }

  for (final key in candidateKeys) {
    if (!isSettingsBackupKeyAllowed(key)) continue;
    try {
      final value = await core.getSetting(key);
      if (value != null && value.isNotEmpty) {
        settings[key] = value;
      }
    } catch (_) {}
  }

  if (runtimeState != null) {
    for (final entry in runtimeState.toSettingsMap().entries) {
      if (isSettingsBackupKeyAllowed(entry.key)) {
        settings[entry.key] = entry.value;
      }
    }
  }

  return SettingsBackupPayload(
    schemaVersion: kSettingsBackupSchemaVersion,
    appVersion: appVersion,
    exportedAt: (now ?? DateTime.now()).toUtc(),
    settings: filterAllowlistedSettings(settings),
  );
}

/// Computes a pre-import diff between [payload] and the active settings in
/// [core] + optional [runtimeState].
Future<SettingsBackupDiff> computeSettingsBackupDiff({
  required FiraCoreService core,
  required SettingsBackupPayload payload,
  SettingsBackupRuntimeState? runtimeState,
}) async {
  final runtimeMap = runtimeState?.toSettingsMap() ?? const <String, String>{};
  final entries = <SettingsBackupDiffEntry>[];
  final keys = payload.settings.keys
      .where(isSettingsBackupKeyAllowed)
      .toList()
    ..sort();

  for (final key in keys) {
    String? current = runtimeMap[key];
    if (current == null) {
      try {
        current = await core.getSetting(key);
      } catch (_) {}
    }
    entries.add(
      SettingsBackupDiffEntry(
        key: key,
        category: categoryForBackupKey(key),
        currentValue: current,
        incomingValue: payload.settings[key]!,
      ),
    );
  }

  // Sort changed entries first within each category for crisp preview readability.
  entries.sort((a, b) {
    if (a.isChanged != b.isChanged) return a.isChanged ? -1 : 1;
    final catCmp = a.category.index.compareTo(b.category.index);
    if (catCmp != 0) return catCmp;
    return a.key.compareTo(b.key);
  });

  return SettingsBackupDiff(payload: payload, entries: entries);
}

/// Atomically restores selected categories from [payload] into [core] and
/// refreshes live Riverpod providers when [ref] is supplied.
///
/// If writing any key fails mid-way, previously written keys in this batch are
/// rolled back to their pre-restore values before rethrowing.
Future<SettingsBackupRestoreResult> restoreSettingsBackup({
  required FiraCoreService core,
  required SettingsBackupPayload payload,
  required Set<SettingsBackupCategory> selectedCategories,
  WidgetRef? ref,
}) async {
  final targetEntries = <MapEntry<String, String>>[];
  final skipped = <String>[...payload.skippedKeys];

  for (final entry in payload.settings.entries) {
    if (!isSettingsBackupKeyAllowed(entry.key)) {
      skipped.add(entry.key);
      continue;
    }
    if (!selectedCategories.contains(categoryForBackupKey(entry.key))) {
      continue;
    }
    targetEntries.add(entry);
  }
  targetEntries.sort((a, b) => a.key.compareTo(b.key));

  // Snapshot previous values so we can roll back on partial write failure.
  final previousValues = <String, String?>{};
  for (final entry in targetEntries) {
    try {
      previousValues[entry.key] = await core.getSetting(entry.key);
    } catch (_) {
      previousValues[entry.key] = null;
    }
  }

  final written = <String>[];
  try {
    for (final entry in targetEntries) {
      await core.setSetting(entry.key, entry.value);
      written.add(entry.key);
    }
  } catch (_) {
    // Best-effort atomic rollback: restore previous values or delete keys
    // that did not exist prior to this restore batch.
    for (final key in written.reversed) {
      final prev = previousValues[key];
      try {
        if (prev == null) {
          await core.deleteSetting(key);
        } else {
          await core.setSetting(key, prev);
        }
      } catch (_) {}
    }
    rethrow;
  }

  if (ref != null && written.isNotEmpty) {
    await _refreshProvidersAfterRestore(
      ref: ref,
      restored: Map<String, String>.fromEntries(targetEntries),
    );
  }

  return SettingsBackupRestoreResult(
    restoredKeys: written,
    skippedSecretOrUnknownKeys: skipped.toSet().toList()..sort(),
  );
}

Future<void> _refreshProvidersAfterRestore({
  required WidgetRef ref,
  required Map<String, String> restored,
}) async {
  final themeRaw = restored[SettingsBackupKeys.themeMode];
  if (themeRaw != null) {
    final mode = switch (themeRaw.trim().toLowerCase()) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
    ref.read(themeModeProvider.notifier).set(mode);
  }

  final oledRaw = restored[SettingsBackupKeys.themeOledBlack];
  if (oledRaw != null) {
    final enabled = oledRaw.trim().toLowerCase() == 'true' || oledRaw == '1';
    ref.read(oledBlackProvider.notifier).set(enabled);
  }

  final localeRaw = restored[SettingsBackupKeys.locale];
  if (localeRaw != null) {
    final parsed = parseBackupLocale(localeRaw);
    if (parsed != null) {
      ref.read(localeProvider.notifier).set(parsed);
    }
  }

  final uiProfileRaw = restored[SettingsBackupKeys.uiProfile];
  if (uiProfileRaw != null) {
    final clean = uiProfileRaw.trim().toLowerCase();
    final override = switch (clean) {
      'tv' => UiProfile.tv,
      'desktop' => UiProfile.desktop,
      'tablet' => UiProfile.tablet,
      'mobile' => UiProfile.mobile,
      _ => null,
    };
    ref.read(uiProfileOverrideProvider.notifier).setOverride(override);
  }

  final subtitleRaw = restored[SettingsBackupKeys.playerSubtitleStyle];
  if (subtitleRaw != null) {
    try {
      final decoded = jsonDecode(subtitleRaw);
      if (decoded is Map<String, dynamic>) {
        await ref
            .read(subtitleStyleConfigProvider.notifier)
            .update(SubtitleStyleConfig.fromJson(decoded));
      }
    } catch (_) {}
  }

  if (restored.containsKey(SettingsBackupKeys.playerEngineSettings)) {
    ref.invalidate(playerEngineSettingsProvider);
  }
  if (restored.containsKey(SettingsBackupKeys.playerBlurayMenuSettings) ||
      restored.keys.any((k) => k.startsWith('bluray.'))) {
    ref.invalidate(blurayMenuSettingsProvider);
  }
  if (restored.containsKey(DesktopTraySettingKeys.trayEnabled) ||
      restored.containsKey(DesktopTraySettingKeys.closeToTray) ||
      restored.keys.any((k) => k.startsWith('desktop_tray.'))) {
    ref.invalidate(desktopTraySettingsProvider);
  }
  if (restored.containsKey(homeShelvesConfigSettingKey)) {
    ref.invalidate(homeShelvesConfigProvider);
  }
  if (restored.containsKey(kOfficialOnlineAnimePluginSettingKey)) {
    ref.invalidate(officialOnlineAnimePluginProvider);
  }
  if (restored.containsKey(kOfficialIptvPluginSettingKey)) {
    ref.invalidate(officialIptvPluginProvider);
  }
  if (restored.containsKey(SettingsBackupKeys.enrichAutoAfterScan)) {
    ref.invalidate(autoEnrichAfterScanProvider);
  }
  if (restored.containsKey(SettingsBackupKeys.scannerSharedIndex)) {
    ref.invalidate(sharedScanIndexProvider);
  }
  if (restored.containsKey(AutoSyncController.settingKey)) {
    ref.invalidate(autoSyncControllerProvider);
  }
  if (restored.containsKey(OfflineWifiOnlyNotifier.settingKey)) {
    ref.invalidate(offlineWifiOnlyProvider);
  }
  if (restored.containsKey(OfflineAutoDownloadCountNotifier.settingKey)) {
    ref.invalidate(offlineAutoDownloadCountProvider);
  }
  if (restored.containsKey(OfflineAutoCleanWatchedNotifier.settingKey)) {
    ref.invalidate(offlineAutoCleanWatchedProvider);
  }
  if (restored.keys.any((k) => k.startsWith('library.'))) {
    ref.invalidate(libraryGridDensityProvider);
    ref.invalidate(libraryPreferencesProvider);
    ref.invalidate(librarySmartCollectionsProvider);
    invalidateAllLibraryProviders(ref);
  }
  if (restored.keys.any((k) => k.startsWith('collections.'))) {
    ref.invalidate(collectionsProvider);
  }
}
