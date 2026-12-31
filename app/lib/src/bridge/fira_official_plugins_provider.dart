// Riverpod providers for Fira Player's 3 Official Modular Plugins (ALL strictly OFF
// by default) plus the in-memory Private Vault unlock session state.
//
// Official Modular Plugins (ALL strictly OFF by default):
// 1. Video Podcasts & RSS/OPML Feeds — `plugins.official_podcasts_enabled` (App Store SAFE)
// 2. Cinema Discovery & Trailers Hub — `plugins.official_discover_enabled` (App Store SAFE)
// 3. Custom GLSL Shader Studio — `plugins.official_shader_studio_enabled` (App Store SAFE)
// 4. Online Anime (Kazumi JSON rule engine) — `plugins.official_online_anime_enabled`
// 5. IPTV Live TV (M3U/M3U8 & XMLTV EPG) — `plugins.official_iptv_enabled`
// 6. yt-download (yt-dlp Offline Downloader) — `plugins.official_yt_download_enabled`
// 7. NSFW Online Metadata & Private Vault (Peach-Mitao + MHTI) — managed by Rust core

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fira_core_service.dart';
import 'fira_nsfw_bridge_ext.dart';

/// Persisted SQLite setting key for the Official Video Podcasts & RSS/OPML plugin.
const String kOfficialPodcastsPluginSettingKey =
    'plugins.official_podcasts_enabled';

/// Persisted SQLite setting key for the Official Cinema Discovery & Trailers Hub plugin.
const String kOfficialDiscoverPluginSettingKey =
    'plugins.official_discover_enabled';

/// Persisted SQLite setting key for the Official Custom GLSL Shader Studio plugin.
const String kOfficialShaderStudioPluginSettingKey =
    'plugins.official_shader_studio_enabled';

/// Persisted SQLite setting key for the Official Online Anime (Kazumi) plugin.
const String kOfficialOnlineAnimePluginSettingKey =
    'plugins.official_online_anime_enabled';

/// Persisted SQLite setting key for the Official IPTV Live TV plugin.
const String kOfficialIptvPluginSettingKey = 'plugins.official_iptv_enabled';

/// Persisted SQLite setting key for the optional built-in `yt-download` (`yt-dlp`) plugin.
const String kOfficialYtDownloadPluginSettingKey =
    'plugins.official_yt_download_enabled';

/// Version token recorded when the user accepts the 18+ NSFW compliance disclaimer.
const String kOfficialNsfwDisclaimerVersion = 'v1.0-2026';

/// Official Online Anime (Kazumi Rules) plugin toggle — strictly OFF by default.
final officialOnlineAnimePluginProvider =
    NotifierProvider<OfficialOnlineAnimePluginNotifier, bool>(
      OfficialOnlineAnimePluginNotifier.new,
    );

class OfficialOnlineAnimePluginNotifier extends Notifier<bool> {
  bool _loaded = false;
  bool _disposed = false;

  @override
  bool build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return false;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(kOfficialOnlineAnimePluginSettingKey);
      if (_disposed) return;
      if (saved == 'true' || saved == '1') {
        state = true;
      } else if (saved == 'false' || saved == '0') {
        state = false;
      }
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            kOfficialOnlineAnimePluginSettingKey,
            enabled ? 'true' : 'false',
          );
    } catch (_) {}
  }

  Future<void> set(bool enabled) => setEnabled(enabled);
}

/// Official IPTV Live TV plugin toggle — strictly OFF by default.
final officialIptvPluginProvider =
    NotifierProvider<OfficialIptvPluginNotifier, bool>(
      OfficialIptvPluginNotifier.new,
    );

class OfficialIptvPluginNotifier extends Notifier<bool> {
  bool _loaded = false;
  bool _disposed = false;

  @override
  bool build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return false;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(kOfficialIptvPluginSettingKey);
      if (_disposed) return;
      if (saved == 'true' || saved == '1') {
        state = true;
      } else if (saved == 'false' || saved == '0') {
        state = false;
      }
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            kOfficialIptvPluginSettingKey,
            enabled ? 'true' : 'false',
          );
    } catch (_) {}
  }

  Future<void> set(bool enabled) => setEnabled(enabled);
}

/// Official NSFW Online Metadata & Private Vault configuration — strictly OFF by default.
final officialNsfwPluginConfigProvider =
    NotifierProvider<OfficialNsfwPluginConfigNotifier, FiraNsfwPluginConfig>(
      OfficialNsfwPluginConfigNotifier.new,
    );

class OfficialNsfwPluginConfigNotifier extends Notifier<FiraNsfwPluginConfig> {
  bool _loaded = false;
  bool _disposed = false;

  @override
  FiraNsfwPluginConfig build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_loaded) {
      _loaded = true;
      unawaited(refresh());
    }
    return const FiraNsfwPluginConfig();
  }

  Future<FiraNsfwPluginConfig> refresh() async {
    try {
      final cfg = await ref.read(firaCoreProvider).getNsfwPluginConfig();
      if (!_disposed) {
        state = cfg;
      }
      return cfg;
    } catch (_) {
      return state;
    }
  }

  Future<FiraNsfwPluginConfig> setEnabled(
    bool enabled, {
    String? disclaimerAcceptedVersion,
  }) async {
    final next = await ref
        .read(firaCoreProvider)
        .setNsfwPluginEnabled(
          enabled,
          disclaimerAcceptedVersion: disclaimerAcceptedVersion,
        );
    if (!_disposed) {
      state = next;
      if (!next.enabled) {
        ref.read(nsfwVaultUnlockedProvider.notifier).lock();
      }
      ref.read(libraryRefreshTickProvider.notifier).bump();
    }
    return next;
  }

  Future<FiraNsfwPluginConfig> updateConfig({
    required bool tmdbR18,
    String? customEndpointUrl,
    required bool autoCropPoster,
    required bool blurThumbnails,
  }) async {
    final next = await ref
        .read(firaCoreProvider)
        .updateNsfwPluginConfig(
          tmdbR18: tmdbR18,
          customEndpointUrl: customEndpointUrl,
          autoCropPoster: autoCropPoster,
          blurThumbnails: blurThumbnails,
        );
    if (!_disposed) {
      state = next;
      ref.read(libraryRefreshTickProvider.notifier).bump();
    }
    return next;
  }

  Future<void> setCustomEndpointToken(String? token) async {
    final cleaned = token?.trim();
    await ref.read(firaCoreProvider).setNsfwCustomEndpointToken(cleaned);
    if (!_disposed) {
      state = state.copyWith(
        hasCustomEndpointToken: cleaned != null && cleaned.isNotEmpty,
      );
    }
  }

  Future<bool> setVaultPin(String? pin) async {
    final hasPin = await ref.read(firaCoreProvider).setNsfwVaultPin(pin);
    if (!_disposed) {
      state = state.copyWith(hasVaultPin: hasPin);
      ref.read(libraryRefreshTickProvider.notifier).bump();
    }
    return hasPin;
  }
}

/// Official Video Podcasts & RSS/OPML Feeds plugin toggle — strictly OFF by default.
final officialPodcastsPluginProvider =
    NotifierProvider<OfficialPodcastsPluginNotifier, bool>(
      OfficialPodcastsPluginNotifier.new,
    );

class OfficialPodcastsPluginNotifier extends Notifier<bool> {
  bool _loaded = false;
  bool _disposed = false;

  @override
  bool build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return false;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(kOfficialPodcastsPluginSettingKey);
      if (_disposed) return;
      if (saved == 'true' || saved == '1') {
        state = true;
      } else if (saved == 'false' || saved == '0') {
        state = false;
      }
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            kOfficialPodcastsPluginSettingKey,
            enabled ? 'true' : 'false',
          );
    } catch (_) {}
  }

  Future<void> set(bool enabled) => setEnabled(enabled);
}

/// Official Cinema Discovery & Trailers Hub plugin toggle — strictly OFF by default.
final officialDiscoverPluginProvider =
    NotifierProvider<OfficialDiscoverPluginNotifier, bool>(
      OfficialDiscoverPluginNotifier.new,
    );

class OfficialDiscoverPluginNotifier extends Notifier<bool> {
  bool _loaded = false;
  bool _disposed = false;

  @override
  bool build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return false;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(kOfficialDiscoverPluginSettingKey);
      if (_disposed) return;
      if (saved == 'true' || saved == '1') {
        state = true;
      } else if (saved == 'false' || saved == '0') {
        state = false;
      }
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            kOfficialDiscoverPluginSettingKey,
            enabled ? 'true' : 'false',
          );
    } catch (_) {}
  }

  Future<void> set(bool enabled) => setEnabled(enabled);
}

/// Official Custom GLSL Shader Studio plugin toggle — strictly OFF by default.
final officialShaderStudioPluginProvider =
    NotifierProvider<OfficialShaderStudioPluginNotifier, bool>(
      OfficialShaderStudioPluginNotifier.new,
    );

class OfficialShaderStudioPluginNotifier extends Notifier<bool> {
  bool _loaded = false;
  bool _disposed = false;

  @override
  bool build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return false;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(kOfficialShaderStudioPluginSettingKey);
      if (_disposed) return;
      if (saved == 'true' || saved == '1') {
        state = true;
      } else if (saved == 'false' || saved == '0') {
        state = false;
      }
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            kOfficialShaderStudioPluginSettingKey,
            enabled ? 'true' : 'false',
          );
    } catch (_) {}
  }

  Future<void> set(bool enabled) => setEnabled(enabled);
}

/// Optional built-in `yt-download` (`yt-dlp`) plugin toggle — strictly OFF by default.
final officialYtDownloadPluginProvider =
    NotifierProvider<OfficialYtDownloadPluginNotifier, bool>(
      OfficialYtDownloadPluginNotifier.new,
    );

class OfficialYtDownloadPluginNotifier extends Notifier<bool> {
  bool _loaded = false;
  bool _disposed = false;
  int _revision = 0;

  @override
  bool build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate(_revision));
    }
    return false;
  }

  Future<void> _hydrate(int expectedRevision) async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(kOfficialYtDownloadPluginSettingKey);
      if (_disposed || _revision != expectedRevision) return;
      if (saved == 'true' || saved == '1') {
        state = true;
      } else if (saved == 'false' || saved == '0') {
        state = false;
      }
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    _revision++;
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            kOfficialYtDownloadPluginSettingKey,
            enabled ? 'true' : 'false',
          );
    } catch (_) {}
    if (!_disposed) {
      ref.read(libraryRefreshTickProvider.notifier).bump();
    }
  }

  Future<void> set(bool enabled) => setEnabled(enabled);
}

/// Pure in-memory Private NSFW Vault unlock state (NEVER persisted; always starts
/// locked as `false` and automatically re-locks when the app pauses or hides).
final nsfwVaultUnlockedProvider =
    NotifierProvider<NsfwVaultUnlockedNotifier, bool>(
      NsfwVaultUnlockedNotifier.new,
    );

class NsfwVaultUnlockedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void unlock() => state = true;

  void lock() => state = false;

  void setUnlocked(bool unlocked) => state = unlocked;
}
