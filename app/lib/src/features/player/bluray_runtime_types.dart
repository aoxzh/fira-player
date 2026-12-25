// Data models, JEP 486 Java compatibility rules, and native process environment
// bridge for Full Blu-ray Disc Menu (HDMV & BD-J) playback.

import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/ffi/ffi.dart' as mk_ffi;

/// Blu-ray region code passed to libmpv `bluray-region`.
enum BlurayRegionCode {
  regionA('a', 'Region A', 'A 区（美洲 / 日 / 港 / 台 / 韩）'),
  regionB('b', 'Region B', 'B 区（欧洲 / 非洲 / 澳洲）'),
  regionC('c', 'Region C', 'C 区（中国大陆 / 俄 / 印）'),
  auto('auto', 'Auto', '自动');

  const BlurayRegionCode(this.mpvValue, this.shortLabelEn, this.labelZh);
  final String mpvValue;
  final String shortLabelEn;
  final String labelZh;

  String label(bool isZh) => isZh ? labelZh : shortLabelEn;
}

/// Persisted Full Blu-ray Disc Menu preferences (SQLite `setting` table).
@immutable
class BlurayMenuSettings {
  const BlurayMenuSettings({
    this.enableFullDiscMenu = true,
    this.regionCode = BlurayRegionCode.regionA,
    this.bypassUoRestrictions = true,
    this.customJavaHome = '',
    this.customLibblurayJar = '',
    this.customLibmpvPath = '',
    this.keyFilePath = '',
  });

  final bool enableFullDiscMenu;
  final BlurayRegionCode regionCode;
  final bool bypassUoRestrictions;
  final String customJavaHome;
  final String customLibblurayJar;
  final String customLibmpvPath;
  final String keyFilePath;

  BlurayMenuSettings copyWith({
    bool? enableFullDiscMenu,
    BlurayRegionCode? regionCode,
    bool? bypassUoRestrictions,
    String? customJavaHome,
    String? customLibblurayJar,
    String? customLibmpvPath,
    String? keyFilePath,
  }) {
    return BlurayMenuSettings(
      enableFullDiscMenu: enableFullDiscMenu ?? this.enableFullDiscMenu,
      regionCode: regionCode ?? this.regionCode,
      bypassUoRestrictions: bypassUoRestrictions ?? this.bypassUoRestrictions,
      customJavaHome: customJavaHome ?? this.customJavaHome,
      customLibblurayJar: customLibblurayJar ?? this.customLibblurayJar,
      customLibmpvPath: customLibmpvPath ?? this.customLibmpvPath,
      keyFilePath: keyFilePath ?? this.keyFilePath,
    );
  }

  Map<String, dynamic> toJson() => {
    'enableFullDiscMenu': enableFullDiscMenu,
    'regionCode': regionCode.name,
    'bypassUoRestrictions': bypassUoRestrictions,
    'customJavaHome': customJavaHome,
    'customLibblurayJar': customLibblurayJar,
    'customLibmpvPath': customLibmpvPath,
    'keyFilePath': keyFilePath,
  };

  factory BlurayMenuSettings.fromJson(Map<String, dynamic> json) {
    BlurayRegionCode parseRegion(Object? raw) {
      if (raw is String) {
        for (final v in BlurayRegionCode.values) {
          if (v.name == raw || v.mpvValue == raw) return v;
        }
      }
      return BlurayRegionCode.regionA;
    }

    return BlurayMenuSettings(
      enableFullDiscMenu: json['enableFullDiscMenu'] is bool
          ? json['enableFullDiscMenu'] as bool
          : true,
      regionCode: parseRegion(json['regionCode']),
      bypassUoRestrictions: json['bypassUoRestrictions'] is bool
          ? json['bypassUoRestrictions'] as bool
          : true,
      customJavaHome: json['customJavaHome'] is String
          ? json['customJavaHome'] as String
          : '',
      customLibblurayJar: json['customLibblurayJar'] is String
          ? json['customLibblurayJar'] as String
          : '',
      customLibmpvPath: json['customLibmpvPath'] is String
          ? json['customLibmpvPath'] as String
          : '',
      keyFilePath: json['keyFilePath'] is String
          ? json['keyFilePath'] as String
          : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BlurayMenuSettings &&
      other.enableFullDiscMenu == enableFullDiscMenu &&
      other.regionCode == regionCode &&
      other.bypassUoRestrictions == bypassUoRestrictions &&
      other.customJavaHome == customJavaHome &&
      other.customLibblurayJar == customLibblurayJar &&
      other.customLibmpvPath == customLibmpvPath &&
      other.keyFilePath == keyFilePath;

  @override
  int get hashCode => Object.hash(
    enableFullDiscMenu,
    regionCode,
    bypassUoRestrictions,
    customJavaHome,
    customLibblurayJar,
    customLibmpvPath,
    keyFilePath,
  );
}

/// Host OS family used to resolve bundled `bdj/jre` & `bdj/` layouts.
enum BlurayHostOs {
  windows,
  macos,
  linux,
  android;

  static BlurayHostOs current() {
    if (Platform.isWindows) return BlurayHostOs.windows;
    if (Platform.isMacOS) return BlurayHostOs.macos;
    if (Platform.isAndroid) return BlurayHostOs.android;
    return BlurayHostOs.linux;
  }
}

/// Origin of the selected Java Runtime Environment for BD-J disc menus.
enum BlurayJavaSource {
  /// Zero-setup minimal `jlink` JRE 21 bundled inside the Fira package (`bdj/jre/`).
  bundled,
  /// App-managed Eclipse Temurin JRE 21 downloaded via 1-click setup.
  downloaded,
  /// User-configured local JRE path in settings.
  custom,
  /// Pre-installed system JVM (`JAVA_HOME`, `PATH`, `/usr/lib/jvm`, Program Files, etc.).
  system,
}

String _joinSubpath(String base, List<String> segments) {
  final sep = base.contains('\\') && !base.contains('/') ? '\\' : '/';
  final trimmed = base.replaceAll(RegExp(r'[/\\]+$'), '');
  return [trimmed, ...segments].join(sep);
}

String _parentDirPath(String path) {
  final cleaned = path.replaceAll(RegExp(r'[/\\]+$'), '');
  final lastSlash = cleaned.lastIndexOf(RegExp(r'[/\\]'));
  if (lastSlash <= 0) return cleaned;
  // Preserve Windows drive root like `C:`
  if (lastSlash == 2 && cleaned.length >= 2 && cleaned[1] == ':') {
    return cleaned.substring(0, 3);
  }
  return cleaned.substring(0, lastSlash);
}

/// Resolves built-in `jlink` JRE 21 candidate directories for a packaged executable
/// across Windows, macOS `.app`, Linux AppImage/tarball, and Android layouts.
List<String> resolveBundledBdjJreDirs({
  required String executablePath,
  BlurayHostOs? hostOs,
  String? androidAppFilesDir,
  String? androidNativeLibDir,
}) {
  final os = hostOs ?? BlurayHostOs.current();
  final exeDir = executablePath.trim().isEmpty
      ? ''
      : _parentDirPath(executablePath.trim());
  final exeParent = exeDir.isEmpty ? '' : _parentDirPath(exeDir);
  final dirs = <String>[];

  void addUnique(String? p) {
    final clean = p?.trim() ?? '';
    if (clean.isNotEmpty && !dirs.contains(clean)) {
      dirs.add(clean);
    }
  }

  switch (os) {
    case BlurayHostOs.windows:
      if (exeDir.isNotEmpty) {
        addUnique(_joinSubpath(exeDir, const ['bdj', 'jre']));
      }
    case BlurayHostOs.macos:
      if (exeParent.isNotEmpty) {
        addUnique(_joinSubpath(exeParent, const ['Resources', 'bdj', 'jre']));
      }
      if (exeDir.isNotEmpty) {
        addUnique(_joinSubpath(exeDir, const ['bdj', 'jre']));
      }
    case BlurayHostOs.linux:
      if (exeDir.isNotEmpty) {
        addUnique(_joinSubpath(exeDir, const ['bdj', 'jre']));
      }
      if (exeParent.isNotEmpty) {
        addUnique(_joinSubpath(exeParent, const ['share', 'bdj', 'jre']));
        addUnique(_joinSubpath(exeParent, const ['lib', 'bdj', 'jre']));
      }
    case BlurayHostOs.android:
      if (androidAppFilesDir != null && androidAppFilesDir.trim().isNotEmpty) {
        final f = androidAppFilesDir.trim();
        addUnique(_joinSubpath(f, const ['bdj', 'jre']));
        addUnique(_joinSubpath(f, const ['bluray_runtime', 'jre']));
        addUnique(_joinSubpath(f, const ['j2re-image']));
        addUnique(_joinSubpath(f, const ['jre']));
      }
      if (androidNativeLibDir != null &&
          androidNativeLibDir.trim().isNotEmpty) {
        addUnique(
          _joinSubpath(androidNativeLibDir.trim(), const ['bdj', 'jre']),
        );
        addUnique(androidNativeLibDir.trim());
      }
  }
  return dirs;
}

/// Resolves built-in `libbluray-j2se` + `libbluray-awt-j2se` JAR directories
/// across Windows, macOS `.app`, Linux AppImage/tarball, and Android layouts.
List<String> resolveBundledBdjJarDirs({
  required String executablePath,
  BlurayHostOs? hostOs,
  String? androidAppFilesDir,
  String? androidNativeLibDir,
}) {
  final os = hostOs ?? BlurayHostOs.current();
  final exeDir = executablePath.trim().isEmpty
      ? ''
      : _parentDirPath(executablePath.trim());
  final exeParent = exeDir.isEmpty ? '' : _parentDirPath(exeDir);
  final dirs = <String>[];

  void addUnique(String? p) {
    final clean = p?.trim() ?? '';
    if (clean.isNotEmpty && !dirs.contains(clean)) {
      dirs.add(clean);
    }
  }

  switch (os) {
    case BlurayHostOs.windows:
      if (exeDir.isNotEmpty) {
        addUnique(_joinSubpath(exeDir, const ['bdj']));
        addUnique(exeDir);
      }
    case BlurayHostOs.macos:
      if (exeParent.isNotEmpty) {
        addUnique(_joinSubpath(exeParent, const ['Resources', 'bdj']));
      }
      if (exeDir.isNotEmpty) {
        addUnique(_joinSubpath(exeDir, const ['bdj']));
      }
    case BlurayHostOs.linux:
      if (exeDir.isNotEmpty) {
        addUnique(_joinSubpath(exeDir, const ['bdj']));
      }
      if (exeParent.isNotEmpty) {
        addUnique(_joinSubpath(exeParent, const ['share', 'bdj']));
        addUnique(_joinSubpath(exeParent, const ['lib', 'bdj']));
      }
    case BlurayHostOs.android:
      if (androidAppFilesDir != null && androidAppFilesDir.trim().isNotEmpty) {
        final f = androidAppFilesDir.trim();
        addUnique(_joinSubpath(f, const ['bdj']));
        addUnique(_joinSubpath(f, const ['bluray_runtime', 'bdj']));
      }
      if (androidNativeLibDir != null &&
          androidNativeLibDir.trim().isNotEmpty) {
        addUnique(_joinSubpath(androidNativeLibDir.trim(), const ['bdj']));
        addUnique(androidNativeLibDir.trim());
      }
  }
  return dirs;
}

/// Discovered Java Runtime Environment candidate for libbluray BD-J menus.
@immutable
class JavaRuntimeCandidate {
  const JavaRuntimeCandidate({
    required this.javaHome,
    required this.jvmLibraryPath,
    this.versionString,
    this.majorVersion,
    this.source = 'system',
  });

  final String javaHome;
  final String jvmLibraryPath;
  final String? versionString;
  final int? majorVersion;
  final String source;

  BlurayJavaSource get javaSource {
    final norm = source.trim().toLowerCase();
    if (norm == 'bundled') return BlurayJavaSource.bundled;
    if (norm == 'downloaded' || norm == 'managed') {
      return BlurayJavaSource.downloaded;
    }
    if (norm == 'custom') return BlurayJavaSource.custom;
    return BlurayJavaSource.system;
  }

  bool get isBundled => javaSource == BlurayJavaSource.bundled;
  bool get isDownloaded => javaSource == BlurayJavaSource.downloaded;
  bool get isSystem => javaSource == BlurayJavaSource.system;

  /// Source preference tie-breaker: custom > bundled > downloaded > system.
  int get sourcePriority => switch (javaSource) {
    BlurayJavaSource.custom => 30,
    BlurayJavaSource.bundled => 20,
    BlurayJavaSource.downloaded => 10,
    BlurayJavaSource.system => 0,
  };

  /// libbluray BD-J requires Java 8-23 (Java 24+ removed SecurityManager via JEP 486).
  bool get isBdjCompatible =>
      majorVersion == null || (majorVersion! >= 8 && majorVersion! <= 23);

  bool get isTooNewForBdj => majorVersion != null && majorVersion! >= 24;

  /// Preference score: prefers LTS 21 > 17 > 11 > 8 > other compatible 8..23.
  int get compatibilityRank {
    if (isTooNewForBdj) return -100;
    return switch (majorVersion) {
      21 => 100,
      17 => 95,
      11 => 90,
      8 => 85,
      int v when v >= 8 && v <= 23 => 70,
      null => 50,
      _ => -50,
    };
  }
}

/// Discovered `libbluray-j2se` + `libbluray-awt-j2se` JAR pair.
@immutable
class BdjJarBundle {
  const BdjJarBundle({
    required this.j2seJarPath,
    this.awtJarPath,
    this.version,
    this.source = 'system',
  });

  final String j2seJarPath;
  final String? awtJarPath;
  final String? version;
  final String source;

  bool get hasAwtJar => awtJarPath != null && awtJarPath!.isNotEmpty;
  bool get isBundled => source.trim().toLowerCase() == 'bundled';
  bool get isDownloaded {
    final s = source.trim().toLowerCase();
    return s == 'downloaded' || s == 'managed';
  }
}

enum BlurayJavaReadiness { ready, missing, incompatibleTooNew, unsupportedOs }

/// Complete readiness snapshot for Full Blu-ray Disc Menu playback (HDMV & BD-J).
@immutable
class BlurayRuntimeStatus {
  const BlurayRuntimeStatus({
    required this.hasLibbluray,
    required this.libmpvPath,
    required this.javaReadiness,
    this.activeJava,
    this.incompatibleJava,
    this.bdjJars,
    this.cacheDir,
    this.persistentDir,
    this.hostOs,
  });

  final bool hasLibbluray;
  final String? libmpvPath;
  final BlurayJavaReadiness javaReadiness;
  final JavaRuntimeCandidate? activeJava;
  final JavaRuntimeCandidate? incompatibleJava;
  final BdjJarBundle? bdjJars;
  final String? cacheDir;
  final String? persistentDir;
  final BlurayHostOs? hostOs;

  BlurayHostOs get effectiveHostOs => hostOs ?? BlurayHostOs.current();
  bool get isAndroid => effectiveHostOs == BlurayHostOs.android;

  bool get hasBdjJars => bdjJars != null;
  bool get hasBundledJre =>
      javaReadiness == BlurayJavaReadiness.ready &&
      (activeJava?.isBundled ?? false);
  bool get hasBundledBdjRuntime =>
      hasBundledJre && (bdjJars?.isBundled ?? false);
  BlurayJavaSource? get activeJavaSource => activeJava?.javaSource;

  /// HDMV interactive menus and direct UDF `.iso` playback require only libbluray.
  bool get canPlayHdmvMenu => hasLibbluray;

  /// BD-J Java menus require libbluray + libbluray-j2se JARs + compatible Java 8-23 JVM.
  /// Java 9-23 also requires the sibling `libbluray-awt-j2se` JAR.
  bool get canPlayBdjMenu {
    if (!hasLibbluray || bdjJars == null) return false;
    if (javaReadiness != BlurayJavaReadiness.ready || activeJava == null) {
      return false;
    }
    final major = activeJava!.majorVersion;
    if (major != null && major >= 9 && !bdjJars!.hasAwtJar) {
      return false;
    }
    return true;
  }

  /// Whether the 1-click desktop Temurin JRE 21 installer applies on this host.
  bool get supportsDesktopBdjInstall =>
      !kIsWeb &&
      javaReadiness != BlurayJavaReadiness.unsupportedOs &&
      (effectiveHostOs == BlurayHostOs.windows ||
          effectiveHostOs == BlurayHostOs.linux ||
          effectiveHostOs == BlurayHostOs.macos);
}

/// Parses a Java version string (e.g. `"21.0.13.1"`, `"1.8.0_402"`, `"25.0.5"`)
/// into its major feature release integer (`21`, `8`, `25`).
int? parseJavaMajorVersion(String? raw) {
  if (raw == null) return null;
  final clean = raw.trim().replaceAll('"', '').replaceAll("'", '');
  if (clean.isEmpty) return null;
  final m = RegExp(r'^(\d+)(?:\.(\d+))?').firstMatch(clean);
  if (m == null) return null;
  final first = int.tryParse(m.group(1)!);
  if (first == null) return null;
  if (first == 1) {
    return int.tryParse(m.group(2) ?? '') ?? 8;
  }
  return first;
}

/// Extracts `JAVA_VERSION` from an OpenJDK/Oracle `release` file body.
(String? version, int? major) parseJdkReleaseContent(String content) {
  for (final line in content.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trim();
    if (trimmed.startsWith('JAVA_VERSION=')) {
      final raw = trimmed
          .substring('JAVA_VERSION='.length)
          .trim()
          .replaceAll('"', '');
      return (raw.isEmpty ? null : raw, parseJavaMajorVersion(raw));
    }
  }
  return (null, null);
}

/// Selects the best BD-J compatible JVM (8..=23) and optionally records an
/// incompatible newer JVM (24+) so the UI can explain JEP 486 clearly.
///
/// Priority: compatible user custom JRE > highest compatible LTS rank (21 > 17 > 11 > 8)
/// with tie-break favoring `bundled` > `downloaded` > `system`.
(JavaRuntimeCandidate? compatible, JavaRuntimeCandidate? incompatibleTooNew)
selectBestBdjJavaCandidate(List<JavaRuntimeCandidate> candidates) {
  JavaRuntimeCandidate? best;
  JavaRuntimeCandidate? newestIncompatible;
  for (final c in candidates) {
    if (c.isBdjCompatible) {
      if (best == null) {
        best = c;
      } else {
        final cCustom = c.javaSource == BlurayJavaSource.custom;
        final bestCustom = best.javaSource == BlurayJavaSource.custom;
        if (cCustom && !bestCustom) {
          best = c;
        } else if (cCustom == bestCustom &&
            (c.compatibilityRank > best.compatibilityRank ||
                (c.compatibilityRank == best.compatibilityRank &&
                    c.sourcePriority > best.sourcePriority))) {
          best = c;
        }
      }
    } else if (c.isTooNewForBdj) {
      if (newestIncompatible == null ||
          (c.majorVersion ?? 0) > (newestIncompatible.majorVersion ?? 0)) {
        newestIncompatible = c;
      }
    }
  }
  return (best, newestIncompatible);
}

/// Cross-platform native process environment injector so libbluray (inside libmpv)
/// immediately observes `JAVA_HOME`, `LIBBLURAY_CP`, `LIBBLURAY_CACHE_ROOT`, and
/// `LIBBLURAY_PERSISTENT_ROOT` without requiring OS-level environment edits.
abstract final class ProcessEnvBridge {
  static final Map<String, String> _applied = <String, String>{};

  static Map<String, String> get appliedVariables => Map.unmodifiable(_applied);

  static bool setEnv(String name, String value) {
    if (kIsWeb || name.trim().isEmpty) return false;
    _applied[name] = value;
    try {
      if (Platform.isWindows) {
        return _setEnvWindows(name, value);
      }
      if (Platform.isLinux || Platform.isMacOS || Platform.isAndroid) {
        return _setEnvPosix(name, value);
      }
    } catch (_) {}
    return false;
  }

  static bool _setEnvWindows(String name, String value) {
    var ok = false;
    final namePtr = name.toNativeUtf16();
    final valuePtr = value.toNativeUtf16();
    try {
      try {
        final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
        final setEnvVar = kernel32.lookupFunction<
          ffi.Int32 Function(
            ffi.Pointer<mk_ffi.Utf16>,
            ffi.Pointer<mk_ffi.Utf16>,
          ),
          int Function(ffi.Pointer<mk_ffi.Utf16>, ffi.Pointer<mk_ffi.Utf16>)
        >('SetEnvironmentVariableW');
        if (setEnvVar(namePtr, valuePtr) != 0) ok = true;
      } catch (_) {}

      try {
        final ucrt = ffi.DynamicLibrary.open('ucrtbase.dll');
        final wputenvS = ucrt.lookupFunction<
          ffi.Int32 Function(
            ffi.Pointer<mk_ffi.Utf16>,
            ffi.Pointer<mk_ffi.Utf16>,
          ),
          int Function(ffi.Pointer<mk_ffi.Utf16>, ffi.Pointer<mk_ffi.Utf16>)
        >('_wputenv_s');
        if (wputenvS(namePtr, valuePtr) == 0) ok = true;
      } catch (_) {}

      try {
        final msvcrt = ffi.DynamicLibrary.open('msvcrt.dll');
        final wputenvS = msvcrt.lookupFunction<
          ffi.Int32 Function(
            ffi.Pointer<mk_ffi.Utf16>,
            ffi.Pointer<mk_ffi.Utf16>,
          ),
          int Function(ffi.Pointer<mk_ffi.Utf16>, ffi.Pointer<mk_ffi.Utf16>)
        >('_wputenv_s');
        if (wputenvS(namePtr, valuePtr) == 0) ok = true;
      } catch (_) {}
    } finally {
      mk_ffi.calloc.free(namePtr);
      mk_ffi.calloc.free(valuePtr);
    }
    return ok;
  }

  static bool _setEnvPosix(String name, String value) {
    final namePtr = name.toNativeUtf8();
    final valuePtr = value.toNativeUtf8();
    try {
      final libc = ffi.DynamicLibrary.process();
      final setenvFn = libc.lookupFunction<
        ffi.Int32 Function(
          ffi.Pointer<mk_ffi.Utf8>,
          ffi.Pointer<mk_ffi.Utf8>,
          ffi.Int32,
        ),
        int Function(ffi.Pointer<mk_ffi.Utf8>, ffi.Pointer<mk_ffi.Utf8>, int)
      >('setenv');
      return setenvFn(namePtr, valuePtr, 1) == 0;
    } finally {
      mk_ffi.calloc.free(namePtr);
      mk_ffi.calloc.free(valuePtr);
    }
  }
}

/// Snapshot returned by Android `MethodChannel('dev.fira.player/platform')`
/// `getAndroidRuntimePaths` (`BlurayAndroidRuntime.kt`).
@immutable
class AndroidBdjRuntimePaths {
  const AndroidBdjRuntimePaths({
    this.filesDir,
    this.nativeLibraryDir,
    this.libmpvPath,
    this.jreDir,
    this.bdjDir,
    this.bdjCacheDir,
    this.bdjPersistentDir,
  });

  final String? filesDir;
  final String? nativeLibraryDir;
  final String? libmpvPath;
  final String? jreDir;
  final String? bdjDir;
  final String? bdjCacheDir;
  final String? bdjPersistentDir;

  factory AndroidBdjRuntimePaths.fromMap(Map<Object?, Object?> map) {
    String? str(String key) {
      final v = map[key];
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    }

    return AndroidBdjRuntimePaths(
      filesDir: str('filesDir'),
      nativeLibraryDir: str('nativeLibraryDir'),
      libmpvPath: str('libmpvPath'),
      jreDir: str('jreDir'),
      bdjDir: str('bdjDir'),
      bdjCacheDir: str('bdjCacheDir'),
      bdjPersistentDir: str('bdjPersistentDir'),
    );
  }
}

/// Optional Android native bridge (`MainActivity.kt` + `BlurayAndroidRuntime.kt`).
/// Fails gracefully with `null`/no-op on non-Android hosts and in widget tests.
abstract final class AndroidBdjPlatformBridge {
  static const MethodChannel _channel = MethodChannel(
    'dev.fira.player/platform',
  );

  static Future<AndroidBdjRuntimePaths?> getRuntimePaths() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getAndroidRuntimePaths',
      );
      if (raw == null) return null;
      return AndroidBdjRuntimePaths.fromMap(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<void> applyBdjEnv({
    String? javaHome,
    String? bdjClasspath,
    String? cacheDir,
    String? persistentDir,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<Object?>('applyAndroidBdjEnv', {
        if (javaHome != null && javaHome.isNotEmpty) 'javaHome': javaHome,
        if (bdjClasspath != null && bdjClasspath.isNotEmpty)
          'bdjClasspath': bdjClasspath,
        if (cacheDir != null && cacheDir.isNotEmpty) 'cacheDir': cacheDir,
        if (persistentDir != null && persistentDir.isNotEmpty)
          'persistentDir': persistentDir,
      });
    } catch (_) {}
  }
}
