// SPDX-License-Identifier: MPL-2.0
// Runtime parser & cache for the Android/bundled `libmpv` Dolby Vision
// capability manifest (`fira.dovi-capability.v2` JSON with `.txt` v1 fallback).
//
// Enforces a granular verification hierarchy separating build-time compilation
// flags and ELF symbols from runtime RPU execution and verified HDR pixel
// output so routing, UI badges, diagnostics, and `DoviP5MpvApplier` never
// overclaim Dolby Vision Profile 5 support.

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

/// Required `libdovi.a` static archive parser entrypoints.
const List<String> kRequiredLibdoviArchiveSymbols = <String>[
  'dovi_parse_rpu',
  'dovi_parse_unspec62_nalu',
];

/// Ordered verification tier of a bundled `libmpv` Dolby Vision capability manifest.
enum MpvDoviVerificationLevel {
  /// No capability manifest present or `PL_HAVE_DOVI` disabled.
  unverified,

  /// Build includes `PL_HAVE_DOVI`, but lacks verified `libdovi` symbols/parser.
  doviBuildOnly,

  /// Build includes `PL_HAVE_DOVI`, `PL_HAVE_LIBDOVI` + required symbols, and
  /// RPU parser entrypoints, while runtime RPU/pixel output is still unverified.
  buildTimeLibdoviAvailable,

  /// Runtime RPU parsing, application, and reshaping have been verified,
  /// while end-to-end HDR pixel output is not yet verified.
  runtimeRpuVerified,

  /// Full end-to-end verified Dolby Vision Profile 5 HDR pixel output.
  verifiedDoviP5Output,
}

/// Parsed `libmpv` Dolby Vision / `libdovi` build & runtime capability manifest.
@immutable
class MpvDoviBuildCapability {
  const MpvDoviBuildCapability({
    this.schema = 'unknown',
    this.verificationScope,
    this.manifestPresent = false,
    this.libplaceboDoviEnabled = false,
    this.libplaceboLibdoviEnabled = false,
    this.libdoviVersion,
    this.libdoviCommit,
    this.libdoviRpuSymbols = const <String, bool>{},
    this.libdoviArchiveSymbols = const <String, bool>{},
    this.ffmpegConfigDoviRpudec = false,
    this.ffmpegDoviRpuObject = false,
    this.binaryDoviRpuMarkers = false,
    this.binaryLibplaceboReshapeMarkers = false,
    this._buildSupportsDovi,
    this._buildHasLibdoviSymbols,
    this._rpuParserAvailable,
    this.rpuRuntimeParsed = false,
    this.rpuApplied = false,
    this.reshapingVerified = false,
    this.rpuRuntimeVerified = false,
    this.pixelOutputVerified = false,
    this.hdrOutputVerified = false,
  });

  /// Safe default when no capability manifest is bundled or readable.
  const MpvDoviBuildCapability.unknown() : this();

  final String schema;

  /// Optional manifest scope marker (e.g. `"build_time_only"`).
  final String? verificationScope;

  final bool manifestPresent;

  /// Legacy build flag: `libplacebo` compiled with `-Ddovi=enabled` (`PL_HAVE_DOVI`).
  final bool libplaceboDoviEnabled;

  /// Legacy build flag: `libplacebo` compiled with `-Dlibdovi=enabled` (`PL_HAVE_LIBDOVI`).
  final bool libplaceboLibdoviEnabled;

  final String? libdoviVersion;
  final String? libdoviCommit;
  final Map<String, bool> libdoviRpuSymbols;
  final Map<String, bool> libdoviArchiveSymbols;
  final bool ffmpegConfigDoviRpudec;
  final bool ffmpegDoviRpuObject;
  final bool binaryDoviRpuMarkers;
  final bool binaryLibplaceboReshapeMarkers;

  final bool? _buildSupportsDovi;
  final bool? _buildHasLibdoviSymbols;
  final bool? _rpuParserAvailable;

  /// Runtime check: Dolby Vision RPU NALUs were parsed at runtime.
  final bool rpuRuntimeParsed;

  /// Runtime check: parsed RPU metadata was applied to the active frame pipeline.
  final bool rpuApplied;

  /// Runtime check: dynamic Dolby Vision reshaping execution was verified.
  final bool reshapingVerified;

  /// Legacy aggregate runtime verification flag (`rpu_runtime_verified`).
  final bool rpuRuntimeVerified;

  /// Runtime/device check: rendered pixel accuracy was verified.
  final bool pixelOutputVerified;

  /// Runtime/device check: 10-bit HDR display output was verified.
  final bool hdrOutputVerified;

  /// True when all 4 `libplacebo`/`libdovi` RPU symbols are recorded present
  /// in the manifest (returns `false` when the symbol table is omitted).
  bool get hasAllRequiredRpuSymbols =>
      kRequiredLibdoviRpuSymbols.every((sym) => libdoviRpuSymbols[sym] == true);

  /// True when all required `libdovi.a` archive parser symbols are recorded
  /// present in the manifest (returns `false` when omitted).
  bool get hasAllRequiredArchiveSymbols => kRequiredLibdoviArchiveSymbols.every(
    (sym) => libdoviArchiveSymbols[sym] == true,
  );

  /// Tier 1 (build): `PL_HAVE_DOVI` / `libplacebo_dovi_enabled`.
  bool get buildSupportsDovi => _buildSupportsDovi ?? libplaceboDoviEnabled;

  /// Tier 2 (build): `PL_HAVE_LIBDOVI` / `libplacebo_libdovi_enabled` AND
  /// required `libdovi` RPU symbols present in the bundled binary.
  ///
  /// When the granular `build_has_libdovi_symbols` key is absent (legacy
  /// manifests), both `libplaceboLibdoviEnabled` and [hasAllRequiredRpuSymbols]
  /// must hold. Even when explicitly set `true`, a non-empty [libdoviRpuSymbols]
  /// table missing any required symbol still fails the check.
  bool get buildHasLibdoviSymbols {
    if (_buildHasLibdoviSymbols != null) {
      if (!_buildHasLibdoviSymbols) return false;
      return libdoviRpuSymbols.isEmpty || hasAllRequiredRpuSymbols;
    }
    return libplaceboLibdoviEnabled && hasAllRequiredRpuSymbols;
  }

  /// Tier 3 (build): FFmpeg + `libdovi` RPU parser entrypoints are built and linked.
  bool get rpuParserAvailable {
    if (_rpuParserAvailable != null) return _rpuParserAvailable;
    return ffmpegConfigDoviRpudec &&
        ffmpegDoviRpuObject &&
        binaryDoviRpuMarkers &&
        binaryLibplaceboReshapeMarkers &&
        hasAllRequiredRpuSymbols &&
        (libdoviArchiveSymbols.isEmpty || hasAllRequiredArchiveSymbols);
  }

  /// True when `libplacebo` was built with `-Ddovi=enabled` (`PL_HAVE_DOVI`).
  bool get hasLibplaceboDovi => buildSupportsDovi;

  /// Build-time capability gate: manifest is loaded AND the bundled `libmpv`
  /// binary includes `PL_HAVE_DOVI`, `PL_HAVE_LIBDOVI` + required symbols, and
  /// the RPU parser path. Does NOT claim runtime or pixel output verification.
  bool get hasBuildTimeLibdoviPath =>
      manifestPresent &&
      buildSupportsDovi &&
      buildHasLibdoviSymbols &&
      rpuParserAvailable;

  /// Runtime RPU verification gate: build-time path is present AND runtime RPU
  /// parsing, application, and reshaping have all been verified.
  bool get hasRuntimeVerifiedDoviRpu =>
      hasBuildTimeLibdoviPath &&
      rpuRuntimeParsed &&
      rpuApplied &&
      reshapingVerified;

  /// End-to-end verified DoVi P5 HDR output gate: runtime RPU verification AND
  /// both pixel output and HDR display output have been verified.
  bool get hasVerifiedDoviP5Output =>
      hasRuntimeVerifiedDoviRpu && pixelOutputVerified && hdrOutputVerified;

  /// Legacy alias narrowed to [hasRuntimeVerifiedDoviRpu].
  ///
  /// Never returns `true` for build-time-only manifests where runtime flags are
  /// `false`. Prefer [hasBuildTimeLibdoviPath] for build-time capability gates,
  /// [hasRuntimeVerifiedDoviRpu] for runtime RPU verification, or
  /// [hasVerifiedDoviP5Output] for end-to-end verified P5 HDR output.
  bool get hasVerifiedLibdoviRpu => hasRuntimeVerifiedDoviRpu;

  /// Highest verification tier honestly supported by this capability snapshot.
  MpvDoviVerificationLevel get verificationLevel {
    if (!manifestPresent) return MpvDoviVerificationLevel.unverified;
    if (hasVerifiedDoviP5Output) {
      return MpvDoviVerificationLevel.verifiedDoviP5Output;
    }
    if (hasRuntimeVerifiedDoviRpu) {
      return MpvDoviVerificationLevel.runtimeRpuVerified;
    }
    if (hasBuildTimeLibdoviPath) {
      return MpvDoviVerificationLevel.buildTimeLibdoviAvailable;
    }
    if (buildSupportsDovi) {
      return MpvDoviVerificationLevel.doviBuildOnly;
    }
    return MpvDoviVerificationLevel.unverified;
  }

  /// Concise, honest diagnostic description that never reports verified output
  /// when runtime/pixel/HDR verification flags are `false`.
  String get statusSummary {
    if (!manifestPresent) {
      return 'unverified build (no capability manifest)';
    }
    final ver = (libdoviVersion ?? '').trim();
    final verSuffix = ver.isNotEmpty ? ' $ver' : '';
    return switch (verificationLevel) {
      MpvDoviVerificationLevel.verifiedDoviP5Output =>
        'verified DoVi P5 HDR output (libplacebo + libdovi$verSuffix)',
      MpvDoviVerificationLevel.runtimeRpuVerified =>
        'runtime-verified libplacebo + libdovi$verSuffix RPU (HDR pixel output unverified)',
      MpvDoviVerificationLevel.buildTimeLibdoviAvailable =>
        'build includes libplacebo + libdovi$verSuffix (runtime/pixel output unverified)',
      MpvDoviVerificationLevel.doviBuildOnly =>
        'libplacebo PL_HAVE_DOVI only (libdovi RPU absent/unverified)',
      MpvDoviVerificationLevel.unverified =>
        'unverified build (PL_HAVE_DOVI disabled)',
    };
  }

  /// Returns an updated copy (e.g. layering device runtime/pixel verification
  /// onto a build-time capability manifest).
  MpvDoviBuildCapability copyWith({
    String? schema,
    String? verificationScope,
    bool? manifestPresent,
    bool? libplaceboDoviEnabled,
    bool? libplaceboLibdoviEnabled,
    String? libdoviVersion,
    String? libdoviCommit,
    Map<String, bool>? libdoviRpuSymbols,
    Map<String, bool>? libdoviArchiveSymbols,
    bool? ffmpegConfigDoviRpudec,
    bool? ffmpegDoviRpuObject,
    bool? binaryDoviRpuMarkers,
    bool? binaryLibplaceboReshapeMarkers,
    bool? buildSupportsDovi,
    bool? buildHasLibdoviSymbols,
    bool? rpuParserAvailable,
    bool? rpuRuntimeParsed,
    bool? rpuApplied,
    bool? reshapingVerified,
    bool? rpuRuntimeVerified,
    bool? pixelOutputVerified,
    bool? hdrOutputVerified,
  }) {
    final nextParsed = rpuRuntimeParsed ?? this.rpuRuntimeParsed;
    final nextApplied = rpuApplied ?? this.rpuApplied;
    final nextReshaping = reshapingVerified ?? this.reshapingVerified;
    return MpvDoviBuildCapability(
      schema: schema ?? this.schema,
      verificationScope: verificationScope ?? this.verificationScope,
      manifestPresent: manifestPresent ?? this.manifestPresent,
      libplaceboDoviEnabled:
          libplaceboDoviEnabled ?? this.libplaceboDoviEnabled,
      libplaceboLibdoviEnabled:
          libplaceboLibdoviEnabled ?? this.libplaceboLibdoviEnabled,
      libdoviVersion: libdoviVersion ?? this.libdoviVersion,
      libdoviCommit: libdoviCommit ?? this.libdoviCommit,
      libdoviRpuSymbols: libdoviRpuSymbols ?? this.libdoviRpuSymbols,
      libdoviArchiveSymbols:
          libdoviArchiveSymbols ?? this.libdoviArchiveSymbols,
      ffmpegConfigDoviRpudec:
          ffmpegConfigDoviRpudec ?? this.ffmpegConfigDoviRpudec,
      ffmpegDoviRpuObject: ffmpegDoviRpuObject ?? this.ffmpegDoviRpuObject,
      binaryDoviRpuMarkers: binaryDoviRpuMarkers ?? this.binaryDoviRpuMarkers,
      binaryLibplaceboReshapeMarkers:
          binaryLibplaceboReshapeMarkers ?? this.binaryLibplaceboReshapeMarkers,
      buildSupportsDovi: buildSupportsDovi ?? _buildSupportsDovi,
      buildHasLibdoviSymbols: buildHasLibdoviSymbols ?? _buildHasLibdoviSymbols,
      rpuParserAvailable: rpuParserAvailable ?? _rpuParserAvailable,
      rpuRuntimeParsed: nextParsed,
      rpuApplied: nextApplied,
      reshapingVerified: nextReshaping,
      rpuRuntimeVerified:
          rpuRuntimeVerified ?? (nextParsed && nextApplied && nextReshaping),
      pixelOutputVerified: pixelOutputVerified ?? this.pixelOutputVerified,
      hdrOutputVerified: hdrOutputVerified ?? this.hdrOutputVerified,
    );
  }

  /// Serializes capability flags using the canonical `fira.dovi-capability.v2`
  /// schema keys (both granular and legacy fields).
  Map<String, dynamic> toJson() => <String, dynamic>{
    'schema': schema,
    if (verificationScope != null) 'verification_scope': verificationScope,
    'build_supports_dovi': buildSupportsDovi,
    'build_has_libdovi_symbols': buildHasLibdoviSymbols,
    'rpu_parser_available': rpuParserAvailable,
    'rpu_runtime_parsed': rpuRuntimeParsed,
    'rpu_applied': rpuApplied,
    'reshaping_verified': reshapingVerified,
    'pixel_output_verified': pixelOutputVerified,
    'hdr_output_verified': hdrOutputVerified,
    'libplacebo_dovi_enabled': libplaceboDoviEnabled,
    'libplacebo_libdovi_enabled': libplaceboLibdoviEnabled,
    if (libdoviVersion != null) 'libdovi_version': libdoviVersion,
    if (libdoviCommit != null) 'libdovi_commit': libdoviCommit,
    'libdovi_rpu_symbols': <String>[
      for (final entry in libdoviRpuSymbols.entries)
        if (entry.value) entry.key,
    ],
    if (libdoviArchiveSymbols.isNotEmpty)
      'libdovi_archive_symbols': <String>[
        for (final entry in libdoviArchiveSymbols.entries)
          if (entry.value) entry.key,
      ],
    'ffmpeg_config_dovi_rpudec': ffmpegConfigDoviRpudec,
    'ffmpeg_dovi_rpu_object': ffmpegDoviRpuObject,
    'binary_dovi_rpu_markers': binaryDoviRpuMarkers,
    'binary_libplacebo_reshape_markers': binaryLibplaceboReshapeMarkers,
    'rpu_runtime_verified': rpuRuntimeVerified,
  };

  /// Parses either Manifest v2/v3 JSON (`fira.dovi-capability.v2`) or legacy v1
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

  /// Parses a Manifest v2/v3 JSON object (`fira.dovi-capability.v2`).
  ///
  /// Accepts both the granular schema keys (`build_supports_dovi`,
  /// `build_has_libdovi_symbols`, `rpu_parser_available`, `rpu_runtime_parsed`,
  /// `rpu_applied`, `reshaping_verified`, `pixel_output_verified`,
  /// `hdr_output_verified`) and legacy v2 keys cleanly.
  factory MpvDoviBuildCapability.fromJson(Map<String, dynamic> json) {
    final schemaRaw = json['schema']?.toString().trim();
    final scopeRaw = json['verification_scope']?.toString().trim();
    final versionRaw = json['libdovi_version']?.toString().trim();
    final commitRaw = json['libdovi_commit']?.toString().trim();

    final buildSupportsDovi = json.containsKey('build_supports_dovi')
        ? _parseBool(json['build_supports_dovi'])
        : null;
    final buildHasLibdoviSymbols = json.containsKey('build_has_libdovi_symbols')
        ? _parseBool(json['build_has_libdovi_symbols'])
        : null;
    final rpuParserAvailable = json.containsKey('rpu_parser_available')
        ? _parseBool(json['rpu_parser_available'])
        : null;

    final hasGranularRuntime =
        json.containsKey('rpu_runtime_parsed') ||
        json.containsKey('rpu_applied') ||
        json.containsKey('reshaping_verified');
    final legacyRuntimeVerified = _parseBool(json['rpu_runtime_verified']);
    final rpuRuntimeParsed = hasGranularRuntime
        ? _parseBool(json['rpu_runtime_parsed'])
        : legacyRuntimeVerified;
    final rpuApplied = hasGranularRuntime
        ? _parseBool(json['rpu_applied'])
        : legacyRuntimeVerified;
    final reshapingVerified = hasGranularRuntime
        ? _parseBool(json['reshaping_verified'])
        : legacyRuntimeVerified;

    final legacyDoviEnabled = json.containsKey('libplacebo_dovi_enabled')
        ? _parseBool(json['libplacebo_dovi_enabled'])
        : (buildSupportsDovi ?? false);
    final legacyLibdoviEnabled = json.containsKey('libplacebo_libdovi_enabled')
        ? _parseBool(json['libplacebo_libdovi_enabled'])
        : (buildHasLibdoviSymbols ?? false);

    return MpvDoviBuildCapability(
      schema: (schemaRaw != null && schemaRaw.isNotEmpty)
          ? schemaRaw
          : 'fira.dovi-capability.v2',
      verificationScope: (scopeRaw != null && scopeRaw.isNotEmpty)
          ? scopeRaw
          : null,
      manifestPresent: true,
      libplaceboDoviEnabled: legacyDoviEnabled,
      libplaceboLibdoviEnabled: legacyLibdoviEnabled,
      libdoviVersion: (versionRaw != null && versionRaw.isNotEmpty)
          ? versionRaw
          : null,
      libdoviCommit: (commitRaw != null && commitRaw.isNotEmpty)
          ? commitRaw
          : null,
      libdoviRpuSymbols: _parseSymbolMap(json['libdovi_rpu_symbols']),
      libdoviArchiveSymbols: _parseSymbolMap(json['libdovi_archive_symbols']),
      ffmpegConfigDoviRpudec: _parseBool(json['ffmpeg_config_dovi_rpudec']),
      ffmpegDoviRpuObject: _parseBool(json['ffmpeg_dovi_rpu_object']),
      binaryDoviRpuMarkers: _parseMarkerFlag(json['binary_dovi_rpu_markers']),
      binaryLibplaceboReshapeMarkers: _parseMarkerFlag(
        json['binary_libplacebo_reshape_markers'],
      ),
      buildSupportsDovi: buildSupportsDovi,
      buildHasLibdoviSymbols: buildHasLibdoviSymbols,
      rpuParserAvailable: rpuParserAvailable,
      rpuRuntimeParsed: rpuRuntimeParsed,
      rpuApplied: rpuApplied,
      reshapingVerified: reshapingVerified,
      rpuRuntimeVerified: json.containsKey('rpu_runtime_verified')
          ? legacyRuntimeVerified
          : (rpuRuntimeParsed && rpuApplied && reshapingVerified),
      pixelOutputVerified: _parseBool(json['pixel_output_verified']),
      hdrOutputVerified: _parseBool(json['hdr_output_verified']),
    );
  }

  /// Parses a legacy Manifest v1 `.txt` file (`key=value` lines), including
  /// the 8 granular capability keys when emitted.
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
    final scopeRaw = entries['verification_scope']?.trim();
    final versionRaw = entries['libdovi_version']?.trim();
    final commitRaw = entries['libdovi_commit']?.trim();

    Map<String, bool> parseCsvSymbols(String? rawCsv) {
      final symbols = <String, bool>{};
      final text = rawCsv ?? '';
      if (text.isEmpty) return const <String, bool>{};
      for (final token in text.split(',')) {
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
      return Map<String, bool>.unmodifiable(symbols);
    }

    final buildSupportsDovi = entries.containsKey('build_supports_dovi')
        ? _parseBool(entries['build_supports_dovi'])
        : null;
    final buildHasLibdoviSymbols =
        entries.containsKey('build_has_libdovi_symbols')
        ? _parseBool(entries['build_has_libdovi_symbols'])
        : null;
    final rpuParserAvailable = entries.containsKey('rpu_parser_available')
        ? _parseBool(entries['rpu_parser_available'])
        : null;

    final hasGranularRuntime =
        entries.containsKey('rpu_runtime_parsed') ||
        entries.containsKey('rpu_applied') ||
        entries.containsKey('reshaping_verified');
    final legacyRuntimeVerified = _parseBool(entries['rpu_runtime_verified']);
    final rpuRuntimeParsed = hasGranularRuntime
        ? _parseBool(entries['rpu_runtime_parsed'])
        : legacyRuntimeVerified;
    final rpuApplied = hasGranularRuntime
        ? _parseBool(entries['rpu_applied'])
        : legacyRuntimeVerified;
    final reshapingVerified = hasGranularRuntime
        ? _parseBool(entries['reshaping_verified'])
        : legacyRuntimeVerified;

    final legacyDoviEnabled = entries.containsKey('libplacebo_dovi_enabled')
        ? _parseBool(entries['libplacebo_dovi_enabled'])
        : (buildSupportsDovi ?? false);
    final legacyLibdoviEnabled =
        entries.containsKey('libplacebo_libdovi_enabled')
        ? _parseBool(entries['libplacebo_libdovi_enabled'])
        : (buildHasLibdoviSymbols ?? false);

    return MpvDoviBuildCapability(
      schema: (schemaRaw != null && schemaRaw.isNotEmpty)
          ? schemaRaw
          : 'fira.dovi-capability.v1',
      verificationScope: (scopeRaw != null && scopeRaw.isNotEmpty)
          ? scopeRaw
          : null,
      manifestPresent: true,
      libplaceboDoviEnabled: legacyDoviEnabled,
      libplaceboLibdoviEnabled: legacyLibdoviEnabled,
      libdoviVersion: (versionRaw != null && versionRaw.isNotEmpty)
          ? versionRaw
          : null,
      libdoviCommit: (commitRaw != null && commitRaw.isNotEmpty)
          ? commitRaw
          : null,
      libdoviRpuSymbols: parseCsvSymbols(entries['libdovi_rpu_symbols']),
      libdoviArchiveSymbols: parseCsvSymbols(
        entries['libdovi_archive_symbols'],
      ),
      ffmpegConfigDoviRpudec: _parseBool(entries['ffmpeg_config_dovi_rpudec']),
      ffmpegDoviRpuObject: _parseBool(entries['ffmpeg_dovi_rpu_object']),
      binaryDoviRpuMarkers: _parseMarkerFlag(entries['binary_dovi_rpu_markers']),
      binaryLibplaceboReshapeMarkers: _parseMarkerFlag(
        entries['binary_libplacebo_reshape_markers'],
      ),
      buildSupportsDovi: buildSupportsDovi,
      buildHasLibdoviSymbols: buildHasLibdoviSymbols,
      rpuParserAvailable: rpuParserAvailable,
      rpuRuntimeParsed: rpuRuntimeParsed,
      rpuApplied: rpuApplied,
      reshapingVerified: reshapingVerified,
      rpuRuntimeVerified: entries.containsKey('rpu_runtime_verified')
          ? legacyRuntimeVerified
          : (rpuRuntimeParsed && rpuApplied && reshapingVerified),
      pixelOutputVerified: _parseBool(entries['pixel_output_verified']),
      hdrOutputVerified: _parseBool(entries['hdr_output_verified']),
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
    final canUseDefaultCache = channel == null && manifestOverride == null;
    if (!forceRefresh && _cached != null && canUseDefaultCache) {
      return _cached!;
    }
    final isAndroid =
        isAndroidOverride ??
        (manifestOverride != null || (!kIsWeb && Platform.isAndroid));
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
      if (canUseDefaultCache && parsed.manifestPresent) {
        _cached = parsed;
      }
      return parsed;
    } on MissingPluginException {
      return const MpvDoviBuildCapability.unknown();
    } catch (_) {
      return const MpvDoviBuildCapability.unknown();
    }
  }
}
