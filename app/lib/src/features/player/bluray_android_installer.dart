// Android BD-J 1-click runtime installer foundation (`arm64-v8a`).
//
// Installs pinned LGPLv2.1+ `libbluray-j2se` & `libbluray-awt-j2se` JARs plus an
// optional user-provided or configurable Android ARM64 bionic JRE archive into
// `<filesDir>/bluray_runtime/`, then invokes Android native `prepareExtractedBdjRuntime`
// (Android 14+ Safer DCL `0555`/`0444`) and `applyAndroidBdjEnv` from `BlurayAndroidRuntime.kt`.
//
// Extracted from `bluray_runtime.dart` to keep feature files well under 1,000 lines.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../bridge/app_diagnostic_log.dart';
import 'bluray_runtime_types.dart';

/// Pinned SHA-256 checksums for LGPLv2.1+ `libbluray` 1.5.1 BD-J JARs
/// (synchronized with `tools/fetch-bdj-jars.sh`).
abstract final class AndroidBdjPinnedAssets {
  static const String bdjVersion = '1.5.1';
  static const String j2seJarName = 'libbluray-j2se-1.5.1.jar';
  static const String awtJarName = 'libbluray-awt-j2se-1.5.1.jar';

  static const String pkgArchiveSha256 =
      '69f006d2a282f28fee68b01f617528f04bec475ac67c03e334f03c606b7cb104';
  static const String j2seJarSha256 =
      '0dfff300ca4e79d18267132fce499b487581dff23d2ae264fdfd0323242718cc';
  static const String awtJarSha256 =
      '3e4f273ced50fb58919175457c5c9c211b5019a46880058f99e8cc8dcfa9489c';

  static const List<String> defaultBdjPackageUrls = [
    'https://geo.mirror.pkgbuild.com/extra/os/x86_64/libbluray-1.5.1-1-x86_64.pkg.tar.zst',
    'https://archive.archlinux.org/packages/l/libbluray/libbluray-1.5.1-1-x86_64.pkg.tar.zst',
  ];

  /// Optional compile-time override for direct Android BD-J JAR bundle archive (`.zip` / `.tar.gz`).
  static const String envBdjBundleUrl = String.fromEnvironment(
    'FIRA_ANDROID_BDJ_JARS_URL',
  );

  /// Optional compile-time override for Android ARM64 bionic OpenJDK JRE archive (`.tar.gz` / `.tar.xz` / `.zip`).
  static const String envArm64JreUrl = String.fromEnvironment(
    'FIRA_ANDROID_BDJ_JRE_URL',
  );

  /// Optional expected SHA-256 hex digest for [envArm64JreUrl].
  static const String envArm64JreSha256 = String.fromEnvironment(
    'FIRA_ANDROID_BDJ_JRE_SHA256',
  );
}

/// Configurable inputs for Android BD-J runtime installation.
@immutable
class AndroidBdjInstallConfig {
  const AndroidBdjInstallConfig({
    this.bdjArchiveUrls = const [],
    this.localBdjArchivePath,
    this.jreArchiveUrl,
    this.jreArchiveSha256,
    this.localJreArchivePath,
    this.verifyPinnedJarHashes = true,
  });

  final List<String> bdjArchiveUrls;
  final String? localBdjArchivePath;
  final String? jreArchiveUrl;
  final String? jreArchiveSha256;
  final String? localJreArchivePath;
  final bool verifyPinnedJarHashes;

  List<String> get effectiveBdjUrls {
    final out = <String>[
      ...bdjArchiveUrls.where((u) => u.trim().isNotEmpty),
      if (AndroidBdjPinnedAssets.envBdjBundleUrl.trim().isNotEmpty)
        AndroidBdjPinnedAssets.envBdjBundleUrl.trim(),
      ...AndroidBdjPinnedAssets.defaultBdjPackageUrls,
    ];
    return out;
  }

  String? get effectiveJreUrl {
    final explicit = jreArchiveUrl?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final fromEnv = AndroidBdjPinnedAssets.envArm64JreUrl.trim();
    return fromEnv.isEmpty ? null : fromEnv;
  }

  String? get effectiveJreSha256 {
    final explicit = jreArchiveSha256?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit.toLowerCase();
    final fromEnv = AndroidBdjPinnedAssets.envArm64JreSha256.trim();
    return fromEnv.isEmpty ? null : fromEnv.toLowerCase();
  }
}

/// Result returned by `BlurayAndroidRuntime.prepareExtractedRuntime` via MethodChannel.
@immutable
class AndroidBdjDclPrepareResult {
  const AndroidBdjDclPrepareResult({
    required this.ok,
    this.path,
    this.soCount = 0,
    this.jarCount = 0,
    this.failedCount = 0,
    this.error,
  });

  final bool ok;
  final String? path;
  final int soCount;
  final int jarCount;
  final int failedCount;
  final String? error;

  factory AndroidBdjDclPrepareResult.fromMap(Map<Object?, Object?> map) =>
      AndroidBdjDclPrepareResult(
        ok: map['ok'] == true,
        path: map['path']?.toString(),
        soCount: (map['soCount'] as num?)?.toInt() ?? 0,
        jarCount: (map['jarCount'] as num?)?.toInt() ?? 0,
        failedCount: (map['failedCount'] as num?)?.toInt() ?? 0,
        error: map['error']?.toString(),
      );
}

/// Summary of an Android BD-J runtime install run.
@immutable
class AndroidBdjInstallReport {
  const AndroidBdjInstallReport({
    required this.runtimeDir,
    this.installedJ2seJarPath,
    this.installedAwtJarPath,
    this.installedJavaHome,
    this.dclPrepare,
    this.appliedEnv = const {},
    this.warnings = const [],
  });

  final String runtimeDir;
  final String? installedJ2seJarPath;
  final String? installedAwtJarPath;
  final String? installedJavaHome;
  final AndroidBdjDclPrepareResult? dclPrepare;
  final Map<String, String> appliedEnv;
  final List<String> warnings;

  bool get hasJars =>
      installedJ2seJarPath != null && installedJ2seJarPath!.isNotEmpty;
  bool get hasJre =>
      installedJavaHome != null && installedJavaHome!.isNotEmpty;
}

/// Platform channel facade for `BlurayAndroidRuntime.kt` install methods.
class AndroidBdjInstallerChannel {
  const AndroidBdjInstallerChannel({
    MethodChannel? channel,
    this.isAndroidOverride,
  }) : _channel = channel ?? _defaultChannel;

  static const MethodChannel _defaultChannel = MethodChannel(
    'dev.fira.player/platform',
  );

  final MethodChannel _channel;
  final bool? isAndroidOverride;

  bool get isAndroid => isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  Future<AndroidBdjRuntimePaths?> getRuntimePaths() async {
    if (!isAndroid) return null;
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

  /// Enforces Android 14+ Safer DCL (`0555` on `.so`, `0444` on `.jar`/`modules`).
  Future<AndroidBdjDclPrepareResult?> prepareExtractedBdjRuntime(
    String targetPath,
  ) async {
    if (!isAndroid || targetPath.trim().isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'prepareExtractedBdjRuntime',
        {'path': targetPath.trim()},
      );
      if (raw == null) return null;
      return AndroidBdjDclPrepareResult.fromMap(raw);
    } catch (e) {
      return AndroidBdjDclPrepareResult(ok: false, path: targetPath, error: '$e');
    }
  }

  /// Applies `JAVA_HOME`, `LIBBLURAY_CP`, `_JAVA_OPTIONS` (`-Xint`), `LD_LIBRARY_PATH`,
  /// `LIBBLURAY_CACHE_ROOT`, and `LIBBLURAY_PERSISTENT_ROOT` via `Os.setenv`.
  Future<Map<String, String>> applyAndroidBdjEnv({
    String? javaHome,
    String? bdjClasspath,
    String? cacheDir,
    String? persistentDir,
    String? extraJavaOptions,
  }) async {
    if (!isAndroid) return const {};
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'applyAndroidBdjEnv',
        {
          if (javaHome != null && javaHome.isNotEmpty) 'javaHome': javaHome,
          if (bdjClasspath != null && bdjClasspath.isNotEmpty)
            'bdjClasspath': bdjClasspath,
          if (cacheDir != null && cacheDir.isNotEmpty) 'cacheDir': cacheDir,
          if (persistentDir != null && persistentDir.isNotEmpty)
            'persistentDir': persistentDir,
          if (extraJavaOptions != null && extraJavaOptions.isNotEmpty)
            'extraJavaOptions': extraJavaOptions,
        },
      );
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries)
          if (entry.key != null && entry.value != null)
            entry.key.toString(): entry.value.toString(),
      };
    } catch (_) {
      return const {};
    }
  }
}

/// Android BD-J 1-click installer foundation for `arm64-v8a` devices.
class BlurayAndroidInstaller {
  BlurayAndroidInstaller({
    AndroidBdjInstallerChannel? channel,
    this.downloader,
  }) : _channel = channel ?? const AndroidBdjInstallerChannel();

  static final BlurayAndroidInstaller instance = BlurayAndroidInstaller();

  final AndroidBdjInstallerChannel _channel;
  final Future<void> Function(
    String url,
    String savePath,
    void Function(int recv, int total)? onProgress,
  )?
  downloader;

  /// Installs BD-J JARs and optional Android ARM64 JRE into `<filesDir>/bluray_runtime/`,
  /// enforces Android 14+ DCL permissions (`prepareExtractedBdjRuntime`), and activates
  /// process-level environment variables (`applyAndroidBdjEnv`).
  Future<AndroidBdjInstallReport> install({
    required BlurayMenuSettings settings,
    required Directory fallbackRuntimeDir,
    AndroidBdjInstallConfig config = const AndroidBdjInstallConfig(),
    void Function(double progress, String stageLabel)? onProgress,
    bool isZh = true,
  }) async {
    final warnings = <String>[];
    final paths = await _channel.getRuntimePaths();
    final runtimeDir = Directory(
      paths?.filesDir != null
          ? '${paths!.filesDir}${Platform.pathSeparator}bluray_runtime'
          : fallbackRuntimeDir.path,
    );
    final bdjDir = Directory(
      paths?.bdjDir ?? '${runtimeDir.path}${Platform.pathSeparator}bdj',
    );
    final jreDir = Directory(
      paths?.jreDir ?? '${runtimeDir.path}${Platform.pathSeparator}jre',
    );
    final cacheDir = Directory(
      paths?.bdjCacheDir ?? '${runtimeDir.path}${Platform.pathSeparator}cache',
    );
    final persistDir = Directory(
      paths?.bdjPersistentDir ??
          '${runtimeDir.path}${Platform.pathSeparator}persistent',
    );
    for (final d in [runtimeDir, bdjDir, jreDir, cacheDir, persistDir]) {
      if (!d.existsSync()) d.createSync(recursive: true);
    }

    onProgress?.call(
      0.08,
      isZh ? '正在准备 Android BD-J 运行目录…' : 'Preparing Android BD-J runtime directory…',
    );

    // 1. Install pinned LGPL libbluray-j2se + libbluray-awt-j2se JARs if absent.
    var (j2sePath, awtPath) = _findInstalledJars(bdjDir);
    if (j2sePath == null || awtPath == null) {
      await _installBdjJars(
        runtimeDir: runtimeDir,
        bdjDir: bdjDir,
        settings: settings,
        config: config,
        onProgress: onProgress,
        isZh: isZh,
      );
      (j2sePath, awtPath) = _findInstalledJars(bdjDir);
    }

    // 2. Install optional Android ARM64 JRE archive (user-provided local archive or configured URL).
    var javaHome = _findInstalledAndroidJavaHome(jreDir, settings.customJavaHome);
    if (javaHome == null) {
      final localJreArchive = _resolveLocalArchiveCandidate(
        config.localJreArchivePath,
        settings.customJavaHome,
      );
      final remoteJreUrl = config.effectiveJreUrl;
      if (localJreArchive != null) {
        onProgress?.call(
          0.45,
          isZh ? '正在解压本地 Android ARM64 JRE…' : 'Extracting local Android ARM64 JRE…',
        );
        await _verifyOptionalSha256(
          localJreArchive,
          config.effectiveJreSha256,
          label: 'Android ARM64 JRE',
        );
        await extractRuntimeArchive(
          archiveFile: localJreArchive,
          destinationDir: jreDir,
        );
        javaHome = _findInstalledAndroidJavaHome(jreDir, settings.customJavaHome);
      } else if (remoteJreUrl != null) {
        final ext = _archiveExtensionOf(remoteJreUrl);
        final dlFile = File(
          '${runtimeDir.path}${Platform.pathSeparator}android-arm64-jre$ext',
        );
        onProgress?.call(
          0.40,
          isZh ? '正在下载 Android ARM64 JRE…' : 'Downloading Android ARM64 JRE…',
        );
        await _downloadFile(
          remoteJreUrl,
          dlFile.path,
          onProgress: (recv, total) {
            if (total > 0) {
              final frac = (recv / total).clamp(0.0, 1.0);
              onProgress?.call(
                0.40 + 0.35 * frac,
                isZh
                    ? '正在下载 Android ARM64 JRE (${(recv / (1024 * 1024)).toStringAsFixed(1)} MB)…'
                    : 'Downloading Android ARM64 JRE (${(recv / (1024 * 1024)).toStringAsFixed(1)} MB)…',
              );
            }
          },
        );
        await _verifyOptionalSha256(
          dlFile,
          config.effectiveJreSha256,
          label: 'Android ARM64 JRE',
        );
        onProgress?.call(
          0.78,
          isZh ? '正在解压 Android ARM64 JRE…' : 'Extracting Android ARM64 JRE…',
        );
        await extractRuntimeArchive(
          archiveFile: dlFile,
          destinationDir: jreDir,
        );
        try {
          if (dlFile.existsSync()) dlFile.deleteSync();
        } catch (_) {}
        javaHome = _findInstalledAndroidJavaHome(jreDir, settings.customJavaHome);
      } else {
        warnings.add(
          isZh
              ? '已就绪 BD-J JAR 组件；如需完整 BD-J Java 菜单，请在设置中指定 Android ARM64 JRE 路径或压缩包。'
              : 'BD-J JARs installed; provide an Android ARM64 JRE path or archive to enable full BD-J Java menus.',
        );
      }
    }

    // 3. Enforce Android 14+ Safer DCL (`0555` .so / `0444` .jar) via BlurayAndroidRuntime.kt.
    onProgress?.call(
      0.88,
      isZh ? '正在配置 Android 14+ 只读加载权限…' : 'Applying Android 14+ DCL read-only permissions…',
    );
    final dclResult = await _channel.prepareExtractedBdjRuntime(runtimeDir.path);
    if (dclResult != null && !dclResult.ok) {
      warnings.add(
        'prepareExtractedBdjRuntime warning: ${dclResult.error ?? 'failedCount=${dclResult.failedCount}'}',
      );
    }

    // 4. Inject JAVA_HOME / LIBBLURAY_CP / _JAVA_OPTIONS (-Xint) / LD_LIBRARY_PATH in-process.
    onProgress?.call(
      0.95,
      isZh ? '正在注入 Android BD-J 运行环境变量…' : 'Activating Android BD-J environment…',
    );
    final appliedEnv = await _channel.applyAndroidBdjEnv(
      javaHome: javaHome,
      bdjClasspath: j2sePath,
      cacheDir: cacheDir.path,
      persistentDir: persistDir.path,
    );

    unawaited(
      AppDiagnosticLog.instance.info(
        'BlurayAndroidInstaller',
        'Android BD-J install complete: j2se=$j2sePath, awt=$awtPath, '
            'javaHome=$javaHome, dclOk=${dclResult?.ok}, envKeys=${appliedEnv.keys.join(",")}',
      ),
    );
    onProgress?.call(
      1.0,
      javaHome != null
          ? (isZh ? 'Android BD-J 运行环境已就绪' : 'Android BD-J runtime ready')
          : (isZh ? 'Android BD-J JAR 已就绪' : 'Android BD-J JARs ready'),
    );

    return AndroidBdjInstallReport(
      runtimeDir: runtimeDir.path,
      installedJ2seJarPath: j2sePath,
      installedAwtJarPath: awtPath,
      installedJavaHome: javaHome,
      dclPrepare: dclResult,
      appliedEnv: appliedEnv,
      warnings: warnings,
    );
  }

  Future<void> _installBdjJars({
    required Directory runtimeDir,
    required Directory bdjDir,
    required BlurayMenuSettings settings,
    required AndroidBdjInstallConfig config,
    void Function(double progress, String stageLabel)? onProgress,
    required bool isZh,
  }) async {
    final localBdj = _resolveLocalArchiveCandidate(
      config.localBdjArchivePath,
      settings.customLibblurayJar,
      allowJar: true,
    );
    if (localBdj != null) {
      if (localBdj.path.toLowerCase().endsWith('.jar')) {
        final base = localBdj.path.split(RegExp(r'[/\\]')).last;
        await localBdj.copy('${bdjDir.path}${Platform.pathSeparator}$base');
        final siblingAwtName = base.replaceFirst(
          'libbluray-j2se',
          'libbluray-awt-j2se',
        );
        final siblingAwt = File(
          '${localBdj.parent.path}${Platform.pathSeparator}$siblingAwtName',
        );
        if (siblingAwt.existsSync()) {
          await siblingAwt.copy(
            '${bdjDir.path}${Platform.pathSeparator}$siblingAwtName',
          );
        }
        return;
      }
      final staging = Directory(
        '${runtimeDir.path}${Platform.pathSeparator}_android_bdj_staging',
      );
      if (staging.existsSync()) staging.deleteSync(recursive: true);
      staging.createSync(recursive: true);
      try {
        await extractRuntimeArchive(
          archiveFile: localBdj,
          destinationDir: staging,
        );
        _copyExtractedBdjJars(staging, bdjDir, verifyPinnedHashes: false);
      } finally {
        try {
          if (staging.existsSync()) staging.deleteSync(recursive: true);
        } catch (_) {}
      }
      return;
    }

    final urls = config.effectiveBdjUrls;
    Object? lastErr;
    for (final url in urls) {
      final ext = _archiveExtensionOf(url);
      final archiveFile = File(
        '${runtimeDir.path}${Platform.pathSeparator}libbluray-bdj$ext',
      );
      final staging = Directory(
        '${runtimeDir.path}${Platform.pathSeparator}_android_bdj_staging',
      );
      try {
        onProgress?.call(
          0.14,
          isZh
              ? '正在下载固定版本 libbluray-j2se 1.5.1…'
              : 'Downloading pinned libbluray-j2se 1.5.1…',
        );
        await _downloadFile(
          url,
          archiveFile.path,
          onProgress: (recv, total) {
            if (total > 0) {
              onProgress?.call(
                0.14 + 0.16 * (recv / total).clamp(0.0, 1.0),
                isZh
                    ? '正在下载 libbluray-j2se (${(recv / 1024).round()} KB)…'
                    : 'Downloading libbluray-j2se (${(recv / 1024).round()} KB)…',
              );
            }
          },
        );
        final isPinnedArchDefault =
            AndroidBdjPinnedAssets.defaultBdjPackageUrls.contains(url);
        if (config.verifyPinnedJarHashes && isPinnedArchDefault) {
          await _verifyOptionalSha256(
            archiveFile,
            AndroidBdjPinnedAssets.pkgArchiveSha256,
            label: 'libbluray-1.5.1 package',
          );
        }
        onProgress?.call(
          0.32,
          isZh ? '正在校验并解压 BD-J JAR 组件…' : 'Verifying & extracting BD-J JARs…',
        );
        if (staging.existsSync()) staging.deleteSync(recursive: true);
        staging.createSync(recursive: true);
        await extractRuntimeArchive(
          archiveFile: archiveFile,
          destinationDir: staging,
        );
        _copyExtractedBdjJars(
          staging,
          bdjDir,
          verifyPinnedHashes:
              config.verifyPinnedJarHashes && isPinnedArchDefault,
        );
        return;
      } catch (e) {
        lastErr = e;
      } finally {
        try {
          if (staging.existsSync()) staging.deleteSync(recursive: true);
          if (archiveFile.existsSync()) archiveFile.deleteSync();
        } catch (_) {}
      }
    }
    throw StateError('Failed to install Android BD-J JARs: $lastErr');
  }

  void _copyExtractedBdjJars(
    Directory staging,
    Directory bdjDir, {
    required bool verifyPinnedHashes,
  }) {
    File? j2seSrc;
    File? awtSrc;
    for (final entity in staging.listSync(recursive: true)) {
      if (entity is! File) continue;
      final name = entity.path.split(RegExp(r'[/\\]')).last.toLowerCase();
      if (name.startsWith('libbluray-j2se') && name.endsWith('.jar')) {
        j2seSrc = entity;
      } else if (name.startsWith('libbluray-awt-j2se') && name.endsWith('.jar')) {
        awtSrc = entity;
      }
    }
    if (j2seSrc == null) {
      throw StateError('libbluray-j2se-*.jar not found inside BD-J archive');
    }
    if (verifyPinnedHashes) {
      final actualJ2se = sha256FileSync(j2seSrc);
      if (actualJ2se != AndroidBdjPinnedAssets.j2seJarSha256) {
        throw StateError(
          'libbluray-j2se SHA-256 mismatch (expected ${AndroidBdjPinnedAssets.j2seJarSha256}, got $actualJ2se)',
        );
      }
      if (awtSrc != null) {
        final actualAwt = sha256FileSync(awtSrc);
        if (actualAwt != AndroidBdjPinnedAssets.awtJarSha256) {
          throw StateError(
            'libbluray-awt-j2se SHA-256 mismatch (expected ${AndroidBdjPinnedAssets.awtJarSha256}, got $actualAwt)',
          );
        }
      }
    }
    final j2seBase = j2seSrc.path.split(RegExp(r'[/\\]')).last;
    j2seSrc.copySync('${bdjDir.path}${Platform.pathSeparator}$j2seBase');
    if (awtSrc != null) {
      final awtBase = awtSrc.path.split(RegExp(r'[/\\]')).last;
      awtSrc.copySync('${bdjDir.path}${Platform.pathSeparator}$awtBase');
    }
  }

  Future<void> _downloadFile(
    String url,
    String savePath, {
    void Function(int recv, int total)? onProgress,
  }) async {
    if (downloader != null) {
      await downloader!(url, savePath, onProgress);
      return;
    }
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 5),
        headers: const {'User-Agent': 'FiraPlayer/0.2'},
      ),
    );
    try {
      await dio.download(url, savePath, onReceiveProgress: onProgress);
    } finally {
      dio.close();
    }
  }

  Future<void> _verifyOptionalSha256(
    File file,
    String? expectedHex, {
    required String label,
  }) async {
    final expected = expectedHex?.trim().toLowerCase();
    if (expected == null || expected.isEmpty) return;
    final actual = sha256FileSync(file);
    if (actual != expected) {
      throw StateError(
        '$label SHA-256 mismatch (expected $expected, got $actual)',
      );
    }
  }

  (String? j2sePath, String? awtPath) _findInstalledJars(Directory bdjDir) {
    if (!bdjDir.existsSync()) return (null, null);
    String? j2se;
    String? awt;
    for (final entity in bdjDir.listSync()) {
      if (entity is! File) continue;
      final lower = entity.path.split(RegExp(r'[/\\]')).last.toLowerCase();
      if (lower.startsWith('libbluray-j2se') && lower.endsWith('.jar')) {
        j2se = entity.path;
      } else if (lower.startsWith('libbluray-awt-j2se') &&
          lower.endsWith('.jar')) {
        awt = entity.path;
      }
    }
    return (j2se, awt);
  }

  String? _findInstalledAndroidJavaHome(
    Directory jreDir,
    String customJavaHome,
  ) {
    final roots = <Directory>[
      if (customJavaHome.trim().isNotEmpty &&
          Directory(customJavaHome.trim()).existsSync())
        Directory(customJavaHome.trim()),
      jreDir,
    ];
    for (final root in roots) {
      if (!root.existsSync()) continue;
      if (_containsAndroidJvm(root)) return root.path;
      try {
        for (final child in root.listSync()) {
          if (child is Directory && _containsAndroidJvm(child)) {
            return child.path;
          }
        }
      } catch (_) {}
    }
    return null;
  }

  bool _containsAndroidJvm(Directory home) {
    final sep = Platform.pathSeparator;
    const rels = [
      'lib/server/libjvm.so',
      'lib/client/libjvm.so',
      'lib/aarch64/server/libjvm.so',
      'lib/aarch64/client/libjvm.so',
      'jre/lib/aarch64/server/libjvm.so',
      'lib/arm/server/libjvm.so',
    ];
    for (final rel in rels) {
      final normalized = rel.replaceAll('/', sep);
      if (File('${home.path}$sep$normalized').existsSync()) return true;
    }
    return false;
  }

  File? _resolveLocalArchiveCandidate(
    String? primary,
    String secondary, {
    bool allowJar = false,
  }) {
    for (final raw in [primary, secondary]) {
      final path = raw?.trim() ?? '';
      if (path.isEmpty) continue;
      final file = File(path);
      if (!file.existsSync()) continue;
      final lower = path.toLowerCase();
      if (_isArchivePath(lower) || (allowJar && lower.endsWith('.jar'))) {
        return file;
      }
    }
    return null;
  }

  bool _isArchivePath(String lower) =>
      lower.endsWith('.zip') ||
      lower.endsWith('.tar') ||
      lower.endsWith('.tar.gz') ||
      lower.endsWith('.tgz') ||
      lower.endsWith('.tar.xz') ||
      lower.endsWith('.txz') ||
      lower.endsWith('.tar.zst');

  String _archiveExtensionOf(String urlOrPath) {
    final lower = urlOrPath.toLowerCase().split('?').first;
    for (final ext in const [
      '.pkg.tar.zst',
      '.tar.zst',
      '.tar.xz',
      '.tar.gz',
      '.tgz',
      '.txz',
      '.zip',
      '.tar',
    ]) {
      if (lower.endsWith(ext)) return ext;
    }
    return '.tar.gz';
  }
}

/// Safely extracts `.zip`, `.tar`, `.tar.gz`/`.tgz` (pure Dart, zero external deps,
/// Zip-Slip protected) or `.tar.xz`/`.tar.zst` (via system `tar`) into [destinationDir].
Future<void> extractRuntimeArchive({
  required File archiveFile,
  required Directory destinationDir,
}) async {
  if (!destinationDir.existsSync()) {
    destinationDir.createSync(recursive: true);
  }
  final lower = archiveFile.path.toLowerCase();
  if (lower.endsWith('.zip')) {
    final bytes = await archiveFile.readAsBytes();
    _extractZipBytes(bytes, destinationDir);
    return;
  }
  if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
    final gzBytes = await archiveFile.readAsBytes();
    final tarBytes = Uint8List.fromList(gzip.decode(gzBytes));
    _extractTarBytes(tarBytes, destinationDir);
    return;
  }
  if (lower.endsWith('.tar')) {
    final tarBytes = await archiveFile.readAsBytes();
    _extractTarBytes(tarBytes, destinationDir);
    return;
  }

  if (Platform.isAndroid && (lower.endsWith('.tar.zst') || lower.endsWith('.zst'))) {
    throw StateError('Android Toybox tar cannot extract .tar.zst (${archiveFile.path}); provide a .tar.gz, .zip, or .jar BD-J bundle (via FIRA_ANDROID_BDJ_JARS_URL or local file).');
  }
  final res = await Process.run('tar', ['-xf', archiveFile.path, '-C', destinationDir.path]);
  if (res.exitCode != 0) {
    final hint = (lower.endsWith('.tar.zst') || lower.endsWith('.zst')) ? ' (zstd unsupported by system tar; use a .tar.gz, .zip, or .jar bundle)' : '';
    throw StateError('Failed to extract ${archiveFile.path} via tar (${res.exitCode})$hint: ${res.stderr}');
  }
}

File _safeTargetFile(Directory root, String entryName) {
  final normalized = entryName
      .replaceAll('\\', '/')
      .replaceFirst(RegExp(r'^\./+'), '');
  if (normalized.isEmpty ||
      normalized.startsWith('/') ||
      normalized.split('/').contains('..')) {
    throw StateError('Blocked unsafe archive entry path: $entryName');
  }
  final canonicalRoot = root.absolute.path;
  final outPath =
      '$canonicalRoot${Platform.pathSeparator}${normalized.replaceAll('/', Platform.pathSeparator)}';
  return File(outPath);
}

void _extractTarBytes(Uint8List bytes, Directory dest) {
  var offset = 0;
  String? paxPathOverride;
  while (offset + 512 <= bytes.length) {
    final header = bytes.sublist(offset, offset + 512);
    if (header.every((b) => b == 0)) break;
    offset += 512;

    final rawName = _readNullTermAscii(header, 0, 100);
    final rawPrefix = _readNullTermAscii(header, 345, 155);
    final sizeOctal = _readNullTermAscii(header, 124, 12).trim();
    final size = int.tryParse(sizeOctal, radix: 8) ?? 0;
    final typeFlag = header[156];

    final dataEnd = offset + size;
    if (dataEnd > bytes.length) {
      throw const FormatException('Truncated tar archive');
    }
    final content = bytes.sublist(offset, dataEnd);
    final padded = ((size + 511) ~/ 512) * 512;
    offset += padded;

    if (typeFlag == 0x78 /* 'x' PAX header */) {
      paxPathOverride = _parsePaxPath(content);
      continue;
    }

    final entryName = paxPathOverride ??
        (rawPrefix.isNotEmpty ? '$rawPrefix/$rawName' : rawName);
    paxPathOverride = null;

    if (entryName.isEmpty || entryName.endsWith('/') || typeFlag == 0x35 /* '5' dir */) {
      continue;
    }
    if (typeFlag == 0 || typeFlag == 0x30 /* '0' normal file */) {
      final outFile = _safeTargetFile(dest, entryName);
      outFile.parent.createSync(recursive: true);
      outFile.writeAsBytesSync(content, flush: true);
    }
  }
}

String _readNullTermAscii(Uint8List data, int start, int length) {
  var end = start;
  final limit = (start + length).clamp(0, data.length);
  while (end < limit && data[end] != 0) {
    end++;
  }
  return utf8.decode(data.sublist(start, end), allowMalformed: true);
}

String? _parsePaxPath(Uint8List data) {
  final text = utf8.decode(data, allowMalformed: true);
  for (final line in text.split('\n')) {
    final idx = line.indexOf(' path=');
    if (idx >= 0) {
      return line.substring(idx + 6).trim();
    }
  }
  return null;
}

void _extractZipBytes(Uint8List bytes, Directory dest) {
  final bd = ByteData.sublistView(bytes);
  // Locate End of Central Directory (EOCD) signature 0x06054b50.
  var eocd = -1;
  final minSearch = (bytes.length - 65557).clamp(0, bytes.length);
  for (var i = bytes.length - 22; i >= minSearch; i--) {
    if (bd.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw const FormatException('Invalid ZIP archive: EOCD missing');

  final entryCount = bd.getUint16(eocd + 10, Endian.little);
  var cdOffset = bd.getUint32(eocd + 16, Endian.little);

  for (var i = 0; i < entryCount; i++) {
    if (cdOffset + 46 > bytes.length ||
        bd.getUint32(cdOffset, Endian.little) != 0x02014b50) {
      throw const FormatException('Invalid ZIP central directory header');
    }
    final method = bd.getUint16(cdOffset + 10, Endian.little);
    final compSize = bd.getUint32(cdOffset + 20, Endian.little);
    final nameLen = bd.getUint16(cdOffset + 28, Endian.little);
    final extraLen = bd.getUint16(cdOffset + 30, Endian.little);
    final commentLen = bd.getUint16(cdOffset + 32, Endian.little);
    final localOffset = bd.getUint32(cdOffset + 42, Endian.little);
    final name = utf8.decode(
      bytes.sublist(cdOffset + 46, cdOffset + 46 + nameLen),
      allowMalformed: true,
    );
    cdOffset += 46 + nameLen + extraLen + commentLen;

    if (name.endsWith('/')) continue;
    if (localOffset + 30 > bytes.length ||
        bd.getUint32(localOffset, Endian.little) != 0x04034b50) {
      throw const FormatException('Invalid ZIP local file header');
    }
    final lNameLen = bd.getUint16(localOffset + 26, Endian.little);
    final lExtraLen = bd.getUint16(localOffset + 28, Endian.little);
    final dataStart = localOffset + 30 + lNameLen + lExtraLen;
    final compBytes = bytes.sublist(dataStart, dataStart + compSize);

    final List<int> plain;
    if (method == 0) {
      plain = compBytes;
    } else if (method == 8) {
      plain = ZLibDecoder(raw: true).convert(compBytes);
    } else {
      throw UnsupportedError('Unsupported ZIP compression method: $method');
    }

    final outFile = _safeTargetFile(dest, name);
    outFile.parent.createSync(recursive: true);
    outFile.writeAsBytesSync(plain, flush: true);
  }
}

/// Computes lowercase hex SHA-256 digest of [file] synchronously (pure Dart FIPS 180-4).
String sha256FileSync(File file) => sha256Bytes(file.readAsBytesSync());

/// Computes lowercase hex SHA-256 digest of [data] (pure Dart FIPS 180-4, zero deps).
String sha256Bytes(Uint8List data) {
  const k = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;

  int rotr(int x, int n) => ((x >>> n) | ((x << (32 - n)) & 0xffffffff));

  final bitLen = data.length * 8;
  final padLen = ((56 - (data.length + 1) % 64) + 64) % 64;
  final padded = Uint8List(data.length + 1 + padLen + 8);
  padded.setRange(0, data.length, data);
  padded[data.length] = 0x80;
  final bd = ByteData.sublistView(padded);
  bd.setUint32(padded.length - 8, (bitLen ~/ 0x100000000) & 0xffffffff);
  bd.setUint32(padded.length - 4, bitLen & 0xffffffff);

  final w = Uint32List(64);
  for (var chunk = 0; chunk < padded.length; chunk += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = bd.getUint32(chunk + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
    h5 = (h5 + f) & 0xffffffff;
    h6 = (h6 + g) & 0xffffffff;
    h7 = (h7 + h) & 0xffffffff;
  }

  String hex32(int v) => v.toRadixString(16).padLeft(8, '0');
  return '${hex32(h0)}${hex32(h1)}${hex32(h2)}${hex32(h3)}'
      '${hex32(h4)}${hex32(h5)}${hex32(h6)}${hex32(h7)}';
}
