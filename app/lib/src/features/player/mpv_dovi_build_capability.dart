// SPDX-License-Identifier: MPL-2.0
// Runtime parser & cache for the Android/bundled `libmpv` Dolby Vision
// capability manifest (`fira.dovi-capability.v2` JSON with `.txt` v1 fallback).
//
// Distinguishes full `libplacebo` + MIT `libdovi` dynamic RPU reshaping builds
// from `PL_HAVE_DOVI`-only or unverified builds so UI badges, diagnostics, and
// `DoviP5MpvApplier` never overclaim RPU support.

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException;

/// Required `libdovi` C-API symbols referenced by `libplacebo` (`src/utils/dolbyvision.c`).
const List<String> kRequiredLibdoviRpuSymbols = <String>[
  'dovi_parse_unspec62_nalu',
  'dovi_rpu_get_header',
  'dovi_rpu_get_vdr_dm_data',
  'pl_hdr_metadata_from_dovi_rpu',
];

/// Parsed `libmpv` Dolby Vision / `libdovi` build capability manifest.
@immutable
class MpvDoviBuildCapability {
  const MpvDoviBuildCapability({
    this.schema = 'unknown',
    this.manifestPresent = false,
    this.libplaceboDoviEnabled = false,
    this.libplaceboLibdoviEnabled = false,
    this.libdoviVersion,
    this.libdoviCommit,
    this.libdoviRpuSymbols = const <String, bool>{},
    this.ffmpegConfigDoviRpudec = false,
    this.ffmpegDoviRpuObject = false,
    this.binaryDoviRpuMarkers = false,
    this.binaryLibplaceboReshapeMarkers = false,
    this.rpuRuntimeVerified = false,
    this.pixelOutputVerified = false,
  });

  /// Safe default when no capability manifest is bundled or readable.
  const MpvDoviBuildCapability.unknown() : this();

  final String schema;
  final bool manifestPresent;
  final bool libplaceboDoviEnabled;
  final bool libplaceboLibdoviEnabled;
  final String? libdoviVersion;
  final String? libdoviCommit;
  final Map<String, bool> libdoviRpuSymbols;
  final bool ffmpegConfigDoviRpudec;
  final bool ffmpegDoviRpuObject;
  final bool binaryDoviRpuMarkers;
  final bool binaryLibplaceboReshapeMarkers;
  final bool rpuRuntimeVerified;
  final bool pixelOutputVerified;

  /// True when `libplacebo` was built with `-Ddovi=enabled` (`PL_HAVE_DOVI`).
  bool get hasLibplaceboDovi => libplaceboDoviEnabled;

  /// True when both `PL_HAVE_DOVI` and `PL_HAVE_LIBDOVI` are enabled in the
  /// bundled `libmpv` build manifest.
  bool get hasVerifiedLibdoviRpu =>
      libplaceboDoviEnabled && libplaceboLibdoviEnabled;

  /// True when all 4 `libplacebo`/`libdovi` RPU symbols are recorded present
  /// in the manifest (returns `false` when the symbol table is omitted).
  bool get hasAllRequiredRpuSymbols =>
      kRequiredLibdoviRpuSymbols.every((sym) => libdoviRpuSymbols[sym] == true);

  /// Concise diagnostic description distinguishing verified `libdovi` dynamic
  /// RPU builds from `PL_HAVE_DOVI`-only or unverified builds.
  String get statusSummary {
    if (!manifestPresent) {
      return 'unverified build (no capability manifest)';
    }
    if (hasVerifiedLibdoviRpu) {
      final ver = (libdoviVersion ?? '').trim();
      final verSuffix = ver.isNotEmpty ? ' $ver' : '';
      return 'verified libplacebo + libdovi$verSuffix dynamic RPU';
    }
    if (hasLibplaceboDovi) {
      return 'libplacebo PL_HAVE_DOVI only (libdovi RPU absent/unverified)';
    }
    return 'unverified build (PL_HAVE_DOVI disabled)';
  }

  /// Parses either Manifest v2 JSON (`fira.dovi-capability.v2`) or legacy v1
  /// key-value text (`fira.dovi-capability.v1`).
  static MpvDoviBuildCapability? tryParse(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map<String, dynamic>) {
          return MpvDoviBuildCapability.fromJson(decoded);
        }
        if (decoded is Map) {
          return MpvDoviBuildCapability.fromJson(
            decoded.map((k, v) => MapEntry(k.toString(), v)),
          );
        }
      } catch (_) {
        return null;
      }
      return null;
    }
    return MpvDoviBuildCapability.fromLegacyTxt(trimmed);
  }

  /// Parses a Manifest v2 JSON object (`fira.dovi-capability.v2`).
  factory MpvDoviBuildCapability.fromJson(Map<String, dynamic> json) {
    final schemaRaw = json['schema']?.toString().trim();
    final versionRaw = json['libdovi_version']?.toString().trim();
    final commitRaw = json['libdovi_commit']?.toString().trim();
    return MpvDoviBuildCapability(
      schema: (schemaRaw != null && schemaRaw.isNotEmpty)
          ? schemaRaw
          : 'fira.dovi-capability.v2',
      manifestPresent: true,
      libplaceboDoviEnabled: _parseBool(json['libplacebo_dovi_enabled']),
      libplaceboLibdoviEnabled: _parseBool(json['libplacebo_libdovi_enabled']),
      libdoviVersion: (versionRaw != null && versionRaw.isNotEmpty)
          ? versionRaw
          : null,
      libdoviCommit: (commitRaw != null && commitRaw.isNotEmpty)
          ? commitRaw
          : null,
      libdoviRpuSymbols: _parseSymbolMap(json['libdovi_rpu_symbols']),
      ffmpegConfigDoviRpudec: _parseBool(json['ffmpeg_config_dovi_rpudec']),
      ffmpegDoviRpuObject: _parseBool(json['ffmpeg_dovi_rpu_object']),
      binaryDoviRpuMarkers: _parseMarkerFlag(json['binary_dovi_rpu_markers']),
      binaryLibplaceboReshapeMarkers: _parseMarkerFlag(
        json['binary_libplacebo_reshape_markers'],
      ),
      rpuRuntimeVerified: _parseBool(json['rpu_runtime_verified']),
      pixelOutputVerified: _parseBool(json['pixel_output_verified']),
    );
  }

  /// Parses a legacy Manifest v1 `.txt` file (`key=value` lines).
  factory MpvDoviBuildCapability.fromLegacyTxt(String raw) {
    final entries = <String, String>{};
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      final key = trimmed.substring(0, eq).trim();
      final value = trimmed.substring(eq + 1).trim();
      if (key.isNotEmpty) entries[key] = value;
    }
    if (entries.isEmpty) {
      return const MpvDoviBuildCapability.unknown();
    }
    final schemaRaw = entries['schema']?.trim();
    final versionRaw = entries['libdovi_version']?.trim();
    final commitRaw = entries['libdovi_commit']?.trim();
    final symbolsRaw = entries['libdovi_rpu_symbols'] ?? '';
    final symbols = <String, bool>{};
    if (symbolsRaw.isNotEmpty) {
      for (final token in symbolsRaw.split(',')) {
        final sym = token.trim();
        if (sym.isEmpty) continue;
        final colon = sym.indexOf(':');
        if (colon > 0) {
          symbols[sym.substring(0, colon).trim()] = _parseBool(
            sym.substring(colon + 1).trim(),
          );
        } else {
          symbols[sym] = true;
        }
      }
    }
    return MpvDoviBuildCapability(
      schema: (schemaRaw != null && schemaRaw.isNotEmpty)
          ? schemaRaw
          : 'fira.dovi-capability.v1',
      manifestPresent: true,
      libplaceboDoviEnabled: _parseBool(entries['libplacebo_dovi_enabled']),
      libplaceboLibdoviEnabled: _parseBool(
        entries['libplacebo_libdovi_enabled'],
      ),
      libdoviVersion: (versionRaw != null && versionRaw.isNotEmpty)
          ? versionRaw
          : null,
      libdoviCommit: (commitRaw != null && commitRaw.isNotEmpty)
          ? commitRaw
          : null,
      libdoviRpuSymbols: Map<String, bool>.unmodifiable(symbols),
      ffmpegConfigDoviRpudec: _parseBool(entries['ffmpeg_config_dovi_rpudec']),
      ffmpegDoviRpuObject: _parseBool(entries['ffmpeg_dovi_rpu_object']),
      binaryDoviRpuMarkers: _parseMarkerFlag(entries['binary_dovi_rpu_markers']),
      binaryLibplaceboReshapeMarkers: _parseMarkerFlag(
        entries['binary_libplacebo_reshape_markers'],
      ),
      rpuRuntimeVerified: _parseBool(entries['rpu_runtime_verified']),
      pixelOutputVerified: _parseBool(entries['pixel_output_verified']),
    );
  }

  static bool _parseBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final norm = value.trim().toLowerCase();
      return norm == 'true' || norm == '1' || norm == 'yes' || norm == 'enabled';
    }
    return false;
  }

  static bool _parseMarkerFlag(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value > 0;
    if (value is Iterable) return value.isNotEmpty;
    if (value is Map) return value.values.any(_parseBool);
    if (value is String) {
      final numVal = int.tryParse(value.trim());
      if (numVal != null) return numVal > 0;
      return _parseBool(value);
    }
    return false;
  }

  static Map<String, bool> _parseSymbolMap(dynamic value) {
    final map = <String, bool>{};
    if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key.toString().trim();
        if (key.isNotEmpty) {
          map[key] = _parseBool(entry.value);
        }
      }
    } else if (value is Iterable) {
      for (final item in value) {
        final sym = item?.toString().trim() ?? '';
        if (sym.isNotEmpty) {
          map[sym] = true;
        }
      }
    }
    return Map<String, bool>.unmodifiable(map);
  }
}

/// MethodChannel query & cache helper for `getMpvDoviCapabilityManifest`.
class MpvDoviCapabilityProbe {
  const MpvDoviCapabilityProbe._();

  static const MethodChannel displayCapabilitiesChannel = MethodChannel(
    'dev.fira.player/display_capabilities',
  );

  static MpvDoviBuildCapability? _cached;

  static MpvDoviBuildCapability? get cached => _cached;

  @visibleForTesting
  static void setCachedForTest(MpvDoviBuildCapability? capability) {
    _cached = capability;
  }

  @visibleForTesting
  static void resetCacheForTest() {
    _cached = null;
  }

  /// Queries the bundled `fira-dovi-capability-manifest.json` from Android assets.
  ///
  /// Returns [MpvDoviBuildCapability.unknown] safely on non-Android platforms,
  /// missing assets, or headless test runs.
  static Future<MpvDoviBuildCapability> query({
    MethodChannel? channel,
    bool forceRefresh = false,
    bool? isAndroidOverride,
    Future<String?> Function()? manifestOverride,
  }) async {
    if (!forceRefresh && _cached != null && manifestOverride == null) {
      return _cached!;
    }
    final isAndroid =
        isAndroidOverride ?? (manifestOverride != null || (!kIsWeb && Platform.isAndroid));
    if (!isAndroid) {
      return const MpvDoviBuildCapability.unknown();
    }
    try {
      final raw = manifestOverride != null
          ? await manifestOverride()
          : await (channel ?? displayCapabilitiesChannel).invokeMethod<String>(
              'getMpvDoviCapabilityManifest',
            );
      final parsed =
          MpvDoviBuildCapability.tryParse(raw) ??
          const MpvDoviBuildCapability.unknown();
      if (manifestOverride == null) {
        _cached = parsed;
      }
      return parsed;
    } on MissingPluginException {
      const unknown = MpvDoviBuildCapability.unknown();
      if (manifestOverride == null) _cached = unknown;
      return unknown;
    } catch (_) {
      const unknown = MpvDoviBuildCapability.unknown();
      if (manifestOverride == null) _cached = unknown;
      return unknown;
    }
  }
}
