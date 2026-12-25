// Full Blu-ray Disc Menu (HDMV & BD-J) runtime manager, JVM/JAR auto-discovery,
// process environment injection, and 1-click Temurin JRE 21 + libbluray-j2se installer.
//
// Ensures libmpv + libbluray 1.5.x can boot commercial HDMV and BD-J interactive
// menus out of the box without requiring users to manually edit JAVA_HOME or LIBBLURAY_CP.
// Specifically guards against JEP 486 (Java 24+ SecurityManager removal) by selecting
// a compatible Java 8-23 runtime (preferring LTS 21/17/11/8).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import 'bluray_android_installer.dart';
import 'bluray_runtime_types.dart';

export 'bluray_runtime_types.dart';

final blurayMenuSettingsProvider =
    NotifierProvider<BlurayMenuSettingsNotifier, BlurayMenuSettings>(
      BlurayMenuSettingsNotifier.new,
    );

class BlurayMenuSettingsNotifier extends Notifier<BlurayMenuSettings> {
  static const String _key = 'player.bluray_menu_settings';
  bool _loaded = false;

  @override
  BlurayMenuSettings build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return const BlurayMenuSettings();
  }

  Future<void> _hydrate() async {
    try {
      final raw = await ref.read(firaCoreProvider).getSetting(_key);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        state = BlurayMenuSettings.fromJson(decoded);
        await BlurayRuntimeManager.instance.syncWithSettings(state);
      }
    } catch (_) {}
  }

  Future<void> update(BlurayMenuSettings next) async {
    state = next;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(_key, jsonEncode(next.toJson()));
    } catch (_) {}
    await BlurayRuntimeManager.instance.syncWithSettings(next);
  }
}

/// Manages Blu-ray HDMV/BD-J runtime discovery, environment setup, binary capability
/// probing, and 1-click official Temurin 21 JRE + LGPL libbluray-j2se installation.
class BlurayRuntimeManager {
  BlurayRuntimeManager._();
  static final BlurayRuntimeManager instance = BlurayRuntimeManager._();

  // Official Eclipse Temurin 21 LTS JRE releases (Java 21 retains SecurityManager
  // compatibility required by libbluray BD-J, unlike Java 24+/JEP 486).
  static const String temurin21WindowsX64Url =
      'https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jre_x64_windows_hotspot_21.0.13.1_2.zip';
  static const String temurin21LinuxX64Url =
      'https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jre_x64_linux_hotspot_21.0.13.1_2.tar.gz';
  static const String temurin21MacArm64Url =
      'https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jre_aarch64_mac_hotspot_21.0.13.1_2.tar.gz';

  // Official LGPLv2.1+ libbluray 1.5.1 platform-independent BD-J JAR archive.
  static const List<String> libblurayBdjPackageUrls = [
    'https://geo.mirror.pkgbuild.com/extra/os/x86_64/libbluray-1.5.1-1-x86_64.pkg.tar.zst',
    'https://archive.archlinux.org/packages/l/libbluray/libbluray-1.5.1-1-x86_64.pkg.tar.zst',
  ];

  final Map<String, bool> _libmpvBlurayCache = <String, bool>{};
  BlurayRuntimeStatus? _lastStatus;
  String? _bootstrappedLibmpvOverride;
  bool? _liveLibblurayProbeResult;

  BlurayRuntimeStatus? get lastStatus => _lastStatus;
  String? get bootstrappedLibmpvOverride => _bootstrappedLibmpvOverride;

  /// Records a live libmpv protocol-list probe result (authoritative once a player runs).
  void recordLiveLibblurayProbe(bool supported) {
    _liveLibblurayProbeResult = supported;
    if (_lastStatus != null && _lastStatus!.hasLibbluray != supported) {
      _lastStatus = BlurayRuntimeStatus(
        hasLibbluray: supported,
        libmpvPath: _lastStatus!.libmpvPath,
        javaReadiness: _lastStatus!.javaReadiness,
        activeJava: _lastStatus!.activeJava,
        incompatibleJava: _lastStatus!.incompatibleJava,
        bdjJars: _lastStatus!.bdjJars,
        cacheDir: _lastStatus!.cacheDir,
        persistentDir: _lastStatus!.persistentDir,
        hostOs: _lastStatus!.hostOs,
      );
    }
  }

  /// Fast synchronous bootstrap invoked from `main()` BEFORE `MediaKit.ensureInitialized()`.
  /// Injects `JAVA_HOME`, `LIBBLURAY_CP`, `LIBBLURAY_CACHE_ROOT`, and `LIBBLURAY_PERSISTENT_ROOT`
  /// so libbluray inherits a ready BD-J environment from the very first frame.
  String? bootstrapBeforeMediaKit() {
    if (kIsWeb) return null;
    try {
      final hostOs = BlurayHostOs.current();
      final exePath = Platform.resolvedExecutable;
      final appRuntimeDir = _resolveDefaultAppRuntimeDirSync();
      final androidFilesDir = Platform.environment['FIRA_ANDROID_FILES_DIR'];
      final androidNativeLibDir =
          Platform.environment['FIRA_ANDROID_NATIVE_LIB_DIR'];

      // Prepare writable BD-J cache & persistent storage dirs.
      if (appRuntimeDir != null) {
        final cacheDir = Directory(
          '$appRuntimeDir${Platform.pathSeparator}cache',
        );
        final persistDir = Directory(
          '$appRuntimeDir${Platform.pathSeparator}persistent',
        );
        if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);
        if (!persistDir.existsSync()) persistDir.createSync(recursive: true);
        ProcessEnvBridge.setEnv('LIBBLURAY_CACHE_ROOT', cacheDir.path);
        ProcessEnvBridge.setEnv('LIBBLURAY_PERSISTENT_ROOT', persistDir.path);
        if (hostOs == BlurayHostOs.android) {
          ProcessEnvBridge.setEnv('XDG_CACHE_HOME', cacheDir.path);
        }
      }

      // Discover built-in or app-managed BD-J JARs synchronously.
      final bundledJarDirs = resolveBundledBdjJarDirs(
        executablePath: exePath,
        hostOs: hostOs,
        androidAppFilesDir: androidFilesDir,
        androidNativeLibDir: androidNativeLibDir,
      );
      final jarBundle = discoverBdjJars(
        bundledSearchDirs: bundledJarDirs,
        downloadedSearchDirs: [
          if (appRuntimeDir != null)
            '$appRuntimeDir${Platform.pathSeparator}bdj',
        ],
        hostOs: hostOs,
      );
      if (jarBundle != null) {
        ProcessEnvBridge.setEnv('LIBBLURAY_CP', jarBundle.j2seJarPath);
      }

      // Discover a compatible Java 8-23 JVM synchronously (preferring built-in jlink JRE 21).
      final bundledJreDirs = resolveBundledBdjJreDirs(
        executablePath: exePath,
        hostOs: hostOs,
        androidAppFilesDir: androidFilesDir,
        androidNativeLibDir: androidNativeLibDir,
      );
      final candidates = discoverJavaCandidates(
        bundledRoots: bundledJreDirs,
        downloadedRoots: [
          if (appRuntimeDir != null)
            '$appRuntimeDir${Platform.pathSeparator}jre',
        ],
        hostOs: hostOs,
      );
      final (compatible, _) = selectBestBdjJavaCandidate(candidates);
      if (compatible != null) {
        ProcessEnvBridge.setEnv('JAVA_HOME', compatible.javaHome);
      }

      // Check optional drop-in Blu-ray libmpv override in app-managed runtime dir.
      if (appRuntimeDir != null && hostOs != BlurayHostOs.android) {
        final libName = Platform.isWindows
            ? 'libmpv-2.dll'
            : (Platform.isLinux ? 'libmpv.so.2' : 'libmpv.dylib');
        final overrideFile = File(
          '$appRuntimeDir${Platform.pathSeparator}libmpv${Platform.pathSeparator}$libName',
        );
        if (overrideFile.existsSync()) {
          _bootstrappedLibmpvOverride = overrideFile.path;
          return overrideFile.path;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Synchronizes process environment variables with user [BlurayMenuSettings]
  /// and returns an up-to-date [BlurayRuntimeStatus] diagnostic snapshot.
  Future<BlurayRuntimeStatus> syncWithSettings(
    BlurayMenuSettings settings, {
    String? activeLibmpvPath,
    String? androidAppFilesDir,
    String? androidNativeLibDir,
  }) async {
    if (kIsWeb) {
      final st = BlurayRuntimeStatus(
        hasLibbluray: _liveLibblurayProbeResult ?? false,
        libmpvPath: activeLibmpvPath,
        javaReadiness: BlurayJavaReadiness.unsupportedOs,
      );
      _lastStatus = st;
      return st;
    }

    final hostOs = BlurayHostOs.current();
    final runtimeBase = await getManagedRuntimeDir();
    final cacheDir = Directory(
      '${runtimeBase.path}${Platform.pathSeparator}cache',
    );
    final persistDir = Directory(
      '${runtimeBase.path}${Platform.pathSeparator}persistent',
    );
    try {
      if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);
      if (!persistDir.existsSync()) persistDir.createSync(recursive: true);
      ProcessEnvBridge.setEnv('LIBBLURAY_CACHE_ROOT', cacheDir.path);
      ProcessEnvBridge.setEnv('LIBBLURAY_PERSISTENT_ROOT', persistDir.path);
      if (hostOs == BlurayHostOs.android) {
        ProcessEnvBridge.setEnv('XDG_CACHE_HOME', cacheDir.path);
        final existingTmp = Platform.environment['TMPDIR']?.trim() ?? '';
        if (existingTmp.isEmpty) {
          ProcessEnvBridge.setEnv('TMPDIR', cacheDir.path);
        }
      }
    } catch (_) {}

    final androidPaths = hostOs == BlurayHostOs.android
        ? await AndroidBdjPlatformBridge.getRuntimePaths()
        : null;
    final resolvedAndroidFiles =
        androidAppFilesDir ??
        androidPaths?.filesDir ??
        Platform.environment['FIRA_ANDROID_FILES_DIR'] ??
        (hostOs == BlurayHostOs.android ? runtimeBase.parent.path : null);
    final resolvedAndroidNativeLib =
        androidNativeLibDir ??
        androidPaths?.nativeLibraryDir ??
        Platform.environment['FIRA_ANDROID_NATIVE_LIB_DIR'];
    final exePath = Platform.resolvedExecutable;

    final bundledJarDirs = resolveBundledBdjJarDirs(
      executablePath: exePath,
      hostOs: hostOs,
      androidAppFilesDir: resolvedAndroidFiles,
      androidNativeLibDir: resolvedAndroidNativeLib,
    );
    final jarBundle = discoverBdjJars(
      customJarPath: settings.customLibblurayJar,
      bundledSearchDirs: bundledJarDirs,
      downloadedSearchDirs: [
        '${runtimeBase.path}${Platform.pathSeparator}bdj',
        if (androidPaths?.bdjDir != null) androidPaths!.bdjDir!,
      ],
      hostOs: hostOs,
    );
    if (jarBundle != null) {
      ProcessEnvBridge.setEnv('LIBBLURAY_CP', jarBundle.j2seJarPath);
    }

    final bundledJreDirs = resolveBundledBdjJreDirs(
      executablePath: exePath,
      hostOs: hostOs,
      androidAppFilesDir: resolvedAndroidFiles,
      androidNativeLibDir: resolvedAndroidNativeLib,
    );
    final javaCandidates = discoverJavaCandidates(
      customJavaHome: settings.customJavaHome,
      bundledRoots: bundledJreDirs,
      downloadedRoots: [
        '${runtimeBase.path}${Platform.pathSeparator}jre',
        if (androidPaths?.jreDir != null) androidPaths!.jreDir!,
      ],
      hostOs: hostOs,
    );
    final (compatible, incompatibleTooNew) = selectBestBdjJavaCandidate(
      javaCandidates,
    );
    if (compatible != null) {
      ProcessEnvBridge.setEnv('JAVA_HOME', compatible.javaHome);
    }
    if (hostOs == BlurayHostOs.android) {
      await AndroidBdjPlatformBridge.applyBdjEnv(
        javaHome: compatible?.javaHome,
        bdjClasspath: jarBundle?.j2seJarPath,
        cacheDir: androidPaths?.bdjCacheDir ?? cacheDir.path,
        persistentDir: androidPaths?.bdjPersistentDir ?? persistDir.path,
      );
    }

    final resolvedMpv =
        activeLibmpvPath ??
        androidPaths?.libmpvPath ??
        _resolveActiveLibmpvPath(
          settings,
          runtimeBase,
          androidNativeLibDir: resolvedAndroidNativeLib,
        );
    final hasBluray =
        _liveLibblurayProbeResult ??
        (resolvedMpv != null && probeLibmpvBinaryForBluray(resolvedMpv));

    final javaReadiness = compatible != null
        ? BlurayJavaReadiness.ready
        : (incompatibleTooNew != null
              ? BlurayJavaReadiness.incompatibleTooNew
              : BlurayJavaReadiness.missing);

    final status = BlurayRuntimeStatus(
      hasLibbluray: hasBluray,
      libmpvPath: resolvedMpv,
      javaReadiness: javaReadiness,
      activeJava: compatible,
      incompatibleJava: incompatibleTooNew,
      bdjJars: jarBundle,
      cacheDir: cacheDir.path,
      persistentDir: persistDir.path,
      hostOs: hostOs,
    );
    _lastStatus = status;
    return status;
  }

  /// Resolves the app-managed Blu-ray runtime folder (`<appSupport>/bluray_runtime`).
  Future<Directory> getManagedRuntimeDir() async {
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory(
        '${support.path}${Platform.pathSeparator}bluray_runtime',
      );
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir;
    } catch (_) {
      final fallback = _resolveDefaultAppRuntimeDirSync();
      final dir = Directory(
        fallback ??
            '${Directory.systemTemp.path}${Platform.pathSeparator}fira_bluray_runtime',
      );
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir;
    }
  }

  /// 1-click installer for official Eclipse Temurin 21 LTS JRE + LGPL `libbluray-j2se`
  /// JARs into `<appSupport>/bluray_runtime/`. Works without admin rights or OS restart.
  Future<BlurayRuntimeStatus> installBdjRuntime({
    required BlurayMenuSettings settings,
    void Function(double progress, String stageLabel)? onProgress,
    bool isZh = true,
  }) async {
    if (kIsWeb || Platform.isIOS) {
      return syncWithSettings(settings);
    }
    if (Platform.isAndroid) {
      final fallbackDir = await getManagedRuntimeDir();
      await BlurayAndroidInstaller.instance.install(
        settings: settings,
        fallbackRuntimeDir: fallbackDir,
        onProgress: onProgress,
        isZh: isZh,
      );
      return syncWithSettings(settings);
    }

    final runtimeDir = await getManagedRuntimeDir();
    final bdjDir = Directory(
      '${runtimeDir.path}${Platform.pathSeparator}bdj',
    );
    final jreDir = Directory(
      '${runtimeDir.path}${Platform.pathSeparator}jre',
    );
    if (!bdjDir.existsSync()) bdjDir.createSync(recursive: true);
    if (!jreDir.existsSync()) jreDir.createSync(recursive: true);

    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 5),
        headers: const {'User-Agent': 'FiraPlayer/0.2'},
      ),
    );

    try {
      // 1. Install LGPL libbluray-j2se + libbluray-awt-j2se JARs if missing.
      final existingJars = discoverBdjJars(
        customJarPath: settings.customLibblurayJar,
        bundledSearchDirs: resolveBundledBdjJarDirs(
          executablePath: Platform.resolvedExecutable,
        ),
        downloadedSearchDirs: [bdjDir.path],
      );
      if (existingJars == null || !existingJars.hasAwtJar) {
        onProgress?.call(
          0.05,
          isZh
              ? '正在下载 LGPL libbluray-j2se 菜单组件…'
              : 'Downloading LGPL libbluray-j2se JARs…',
        );
        final pkgFile = File(
          '${runtimeDir.path}${Platform.pathSeparator}libbluray-bdj.pkg.tar.zst',
        );
        Object? lastErr;
        var downloaded = false;
        for (final url in libblurayBdjPackageUrls) {
          try {
            await dio.download(
              url,
              pkgFile.path,
              onReceiveProgress: (recv, total) {
                if (total > 0) {
                  onProgress?.call(
                    0.05 + 0.10 * (recv / total).clamp(0.0, 1.0),
                    isZh
                        ? '正在下载 libbluray-j2se (${(recv / 1024).round()} KB)…'
                        : 'Downloading libbluray-j2se (${(recv / 1024).round()} KB)…',
                  );
                }
              },
            );
            downloaded = true;
            break;
          } catch (e) {
            lastErr = e;
          }
        }
        if (!downloaded) {
          throw StateError('Failed to download libbluray-j2se: $lastErr');
        }
        onProgress?.call(
          0.16,
          isZh ? '正在解压 libbluray-j2se 组件…' : 'Extracting libbluray-j2se JARs…',
        );
        final staging = Directory(
          '${runtimeDir.path}${Platform.pathSeparator}_bdj_extract',
        );
        if (staging.existsSync()) staging.deleteSync(recursive: true);
        staging.createSync(recursive: true);
        final res = await Process.run('tar', [
          '-xf',
          pkgFile.path,
          '-C',
          staging.path,
          'usr/share/java',
        ]);
        if (res.exitCode != 0) {
          throw StateError(
            'tar extract libbluray-j2se failed (${res.exitCode}): ${res.stderr}',
          );
        }
        for (final entity in staging.listSync(recursive: true)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.jar')) {
            final base = entity.path.split(RegExp(r'[/\\]')).last;
            entity.copySync('${bdjDir.path}${Platform.pathSeparator}$base');
          }
        }
        try {
          staging.deleteSync(recursive: true);
          if (pkgFile.existsSync()) pkgFile.deleteSync();
        } catch (_) {}
      }

      // 2. Install Eclipse Temurin 21 LTS JRE if no compatible Java 8-23 JVM is present.
      final current = await syncWithSettings(settings);
      if (current.javaReadiness != BlurayJavaReadiness.ready) {
        final jreUrl = Platform.isWindows
            ? temurin21WindowsX64Url
            : (Platform.isMacOS ? temurin21MacArm64Url : temurin21LinuxX64Url);
        final isZip = jreUrl.endsWith('.zip');
        final archive = File(
          '${runtimeDir.path}${Platform.pathSeparator}temurin21-jre.${isZip ? 'zip' : 'tar.gz'}',
        );
        onProgress?.call(
          0.20,
          isZh
              ? '正在下载官方 Eclipse Temurin JRE 21 LTS (~49 MB)…'
              : 'Downloading Eclipse Temurin JRE 21 LTS (~49 MB)…',
        );
        await dio.download(
          jreUrl,
          archive.path,
          onReceiveProgress: (recv, total) {
            if (total > 0) {
              final frac = (recv / total).clamp(0.0, 1.0);
              onProgress?.call(
                0.20 + 0.65 * frac,
                isZh
                    ? '正在下载 Temurin JRE 21 (${(recv / (1024 * 1024)).toStringAsFixed(1)} / ${(total / (1024 * 1024)).toStringAsFixed(1)} MB)…'
                    : 'Downloading Temurin JRE 21 (${(recv / (1024 * 1024)).toStringAsFixed(1)} / ${(total / (1024 * 1024)).toStringAsFixed(1)} MB)…',
              );
            }
          },
        );
        onProgress?.call(
          0.88,
          isZh ? '正在解压并配置 BD-J Java 运行环境…' : 'Extracting BD-J Java runtime…',
        );
        if (jreDir.existsSync()) jreDir.deleteSync(recursive: true);
        jreDir.createSync(recursive: true);
        final extractRes = isZip
            ? await Process.run('tar', ['-xf', archive.path, '-C', jreDir.path])
            : await Process.run('tar', [
                '-xzf',
                archive.path,
                '-C',
                jreDir.path,
              ]);
        if (extractRes.exitCode != 0 && Platform.isWindows && isZip) {
          final ps = await Process.run('powershell', [
            '-NoProfile',
            '-Command',
            "Expand-Archive -LiteralPath '${archive.path.replaceAll("'", "''")}' -DestinationPath '${jreDir.path.replaceAll("'", "''")}' -Force",
          ]);
          if (ps.exitCode != 0) {
            throw StateError(
              'JRE archive extraction failed: ${extractRes.stderr} / ${ps.stderr}',
            );
          }
        } else if (extractRes.exitCode != 0) {
          throw StateError(
            'JRE archive extraction failed (${extractRes.exitCode}): ${extractRes.stderr}',
          );
        }
        try {
          if (archive.existsSync()) archive.deleteSync();
        } catch (_) {}
      }

      onProgress?.call(
        0.97,
        isZh ? '正在验证并注入运行环境变量…' : 'Verifying and activating BD-J runtime…',
      );
      final updated = await syncWithSettings(settings);
      unawaited(
        AppDiagnosticLog.instance.info(
          'BlurayRuntime',
          'BD-J setup finished: libbluray=${updated.hasLibbluray}, '
              'jars=${updated.bdjJars?.j2seJarPath}, '
              'java=${updated.activeJava?.javaHome} (${updated.activeJava?.versionString})',
        ),
      );
      onProgress?.call(1.0, isZh ? 'BD-J 运行环境已就绪' : 'BD-J runtime ready');
      return updated;
    } finally {
      dio.close();
    }
  }

  /// Scans [libmpvPath] in bounded chunks for `libbluray` + `LIBBLURAY_CP` markers
  /// (cached per file path).
  bool probeLibmpvBinaryForBluray(String libmpvPath) {
    final cached = _libmpvBlurayCache[libmpvPath];
    if (cached != null) return cached;
    final file = File(libmpvPath);
    if (!file.existsSync()) {
      _libmpvBlurayCache[libmpvPath] = false;
      return false;
    }
    var foundBluray = false;
    var foundCp = false;
    RandomAccessFile? raf;
    try {
      raf = file.openSync(mode: FileMode.read);
      final len = file.lengthSync();
      const chunkSize = 2 * 1024 * 1024;
      const overlap = 64;
      var offset = 0;
      while (offset < len && !(foundBluray && foundCp)) {
        final readLen = (len - offset).clamp(0, chunkSize);
        raf.setPositionSync(offset);
        final bytes = raf.readSync(readLen);
        final text = latin1.decode(bytes);
        if (!foundBluray && text.contains('libbluray')) foundBluray = true;
        if (!foundCp && text.contains('LIBBLURAY_CP')) foundCp = true;
        if (offset + readLen >= len) break;
        offset += readLen - overlap;
      }
    } catch (_) {
      return false;
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
    final result = foundBluray && foundCp;
    _libmpvBlurayCache[libmpvPath] = result;
    return result;
  }

  /// Discovers all valid `libbluray-j2se-*.jar` + optional sibling `libbluray-awt-j2se-*.jar`.
  BdjJarBundle? discoverBdjJars({
    String customJarPath = '',
    List<String> bundledSearchDirs = const [],
    List<String> downloadedSearchDirs = const [],
    List<String> extraSearchDirs = const [],
    BlurayHostOs? hostOs,
    bool includeSystemPaths = true,
  }) {
    final os = hostOs ?? BlurayHostOs.current();

    BdjJarBundle? inspectJarFile(File j2seFile, String source) {
      if (!j2seFile.existsSync()) return null;
      final dir = j2seFile.parent;
      final name = j2seFile.path.split(RegExp(r'[/\\]')).last;
      final versionMatch = RegExp(
        r'libbluray-j2se-([0-9.]+)\.jar$',
        caseSensitive: false,
      ).firstMatch(name);
      final ver = versionMatch?.group(1);

      String? awtPath;
      if (ver != null) {
        final exactAwt = File(
          '${dir.path}${Platform.pathSeparator}libbluray-awt-j2se-$ver.jar',
        );
        if (exactAwt.existsSync()) awtPath = exactAwt.path;
      }
      if (awtPath == null) {
        try {
          for (final e in dir.listSync()) {
            if (e is File) {
              final bn = e.path.split(RegExp(r'[/\\]')).last.toLowerCase();
              if (bn.startsWith('libbluray-awt-j2se') && bn.endsWith('.jar')) {
                awtPath = e.path;
                break;
              }
            }
          }
        } catch (_) {}
      }
      return BdjJarBundle(
        j2seJarPath: j2seFile.path,
        awtJarPath: awtPath,
        version: ver,
        source: source,
      );
    }

    // 1. Explicit custom file or folder
    final customClean = customJarPath.trim();
    if (customClean.isNotEmpty) {
      final f = File(customClean);
      if (f.existsSync()) {
        final hit = inspectJarFile(f, 'custom');
        if (hit != null) return hit;
      }
      final d = Directory(customClean);
      if (d.existsSync()) {
        final hit = _findJ2seJarInDir(d, (f) => inspectJarFile(f, 'custom'));
        if (hit != null) return hit;
      }
    }

    // 2. Built-in bundled dirs (`<exeDir>/bdj`, `Resources/bdj`, `share/bdj`, `lib/bdj`)
    for (final dirPath in bundledSearchDirs) {
      final d = Directory(dirPath);
      if (d.existsSync()) {
        final hit = _findJ2seJarInDir(d, (f) => inspectJarFile(f, 'bundled'));
        if (hit != null) return hit;
      }
    }

    // 3. App-managed downloaded dirs & caller extra search dirs
    for (final dirPath in [...downloadedSearchDirs, ...extraSearchDirs]) {
      final d = Directory(dirPath);
      if (d.existsSync()) {
        final hit = _findJ2seJarInDir(
          d,
          (f) => inspectJarFile(f, 'downloaded'),
        );
        if (hit != null) return hit;
      }
    }

    if (!includeSystemPaths) return null;

    // 4. Existing LIBBLURAY_CP environment variable
    final envCp = Platform.environment['LIBBLURAY_CP']?.trim() ?? '';
    if (envCp.isNotEmpty) {
      final sep = os == BlurayHostOs.windows ? ';' : ':';
      for (final token in envCp.split(sep)) {
        final clean = token.trim();
        if (clean.isEmpty) continue;
        final hit = inspectJarFile(File(clean), 'env');
        if (hit != null) return hit;
      }
    }

    // 5. OS standard Java share paths
    final osDirs = os == BlurayHostOs.linux
        ? const ['/usr/share/java', '/usr/local/share/java']
        : (os == BlurayHostOs.macos
              ? const ['/opt/homebrew/share/java', '/usr/local/share/java']
              : const <String>[]);
    for (final p in osDirs) {
      final d = Directory(p);
      if (d.existsSync()) {
        final hit = _findJ2seJarInDir(d, (f) => inspectJarFile(f, 'system'));
        if (hit != null) return hit;
      }
    }
    return null;
  }

  BdjJarBundle? _findJ2seJarInDir(
    Directory dir,
    BdjJarBundle? Function(File) inspectJarFile,
  ) {
    try {
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) {
            final name = f.path.split(RegExp(r'[/\\]')).last.toLowerCase();
            return name.startsWith('libbluray-j2se') && name.endsWith('.jar');
          })
          .toList()
        ..sort((a, b) => b.path.compareTo(a.path));
      for (final f in files) {
        final hit = inspectJarFile(f);
        if (hit != null) return hit;
      }
    } catch (_) {}
    return null;
  }

  /// Discovers all local JRE/JDK candidates across custom path, built-in `bdj/jre`,
  /// app-managed downloaded JRE, `JAVA_HOME`, `PATH`, and OS standard JVM locations.
  List<JavaRuntimeCandidate> discoverJavaCandidates({
    String customJavaHome = '',
    List<String> bundledRoots = const [],
    List<String> downloadedRoots = const [],
    List<String> extraRoots = const [],
    BlurayHostOs? hostOs,
    bool includeSystemPaths = true,
  }) {
    final os = hostOs ?? BlurayHostOs.current();
    final seenHomes = <String>{};
    final out = <JavaRuntimeCandidate>[];

    void inspectCandidateDir(String rawPath, String source) {
      final clean = rawPath.trim();
      if (clean.isEmpty) return;
      final dir = Directory(clean);
      if (!dir.existsSync()) return;

      final normalizedKey = dir.path.toLowerCase();
      if (!seenHomes.add(normalizedKey)) return;

      final jvmLib = _findJvmLibraryInHome(dir.path, hostOs: os);
      if (jvmLib != null) {
        final releaseFile = File('${dir.path}${Platform.pathSeparator}release');
        String? ver;
        int? major;
        if (releaseFile.existsSync()) {
          try {
            final parsed = parseJdkReleaseContent(releaseFile.readAsStringSync());
            ver = parsed.$1;
            major = parsed.$2;
          } catch (_) {}
        }
        out.add(
          JavaRuntimeCandidate(
            javaHome: dir.path,
            jvmLibraryPath: jvmLib,
            versionString: ver,
            majorVersion: major,
            source: source,
          ),
        );
        return;
      }

      if (os == BlurayHostOs.macos) {
        final selfMacHome = '${dir.path}/Contents/Home';
        if (Directory(selfMacHome).existsSync()) {
          inspectCandidateDir(selfMacHome, source);
        }
      }

      // Check 1 level deeper (e.g. `<jreDir>/jdk-21.0.13.1+2-jre` or macOS `Contents/Home`).
      try {
        for (final child in dir.listSync()) {
          if (child is! Directory) continue;
          if (os == BlurayHostOs.macos) {
            final macHome = '${child.path}/Contents/Home';
            if (Directory(macHome).existsSync()) {
              inspectCandidateDir(macHome, source);
            }
          }
          final childJvm = _findJvmLibraryInHome(child.path, hostOs: os);
          if (childJvm != null) {
            inspectCandidateDir(child.path, source);
          }
        }
      } catch (_) {}
    }

    if (customJavaHome.trim().isNotEmpty) {
      inspectCandidateDir(customJavaHome, 'custom');
    }
    for (final root in bundledRoots) {
      inspectCandidateDir(root, 'bundled');
    }
    for (final root in [...downloadedRoots, ...extraRoots]) {
      inspectCandidateDir(root, 'downloaded');
    }

    if (!includeSystemPaths) return out;

    final envJavaHome = Platform.environment['JAVA_HOME']?.trim() ?? '';
    if (envJavaHome.isNotEmpty) {
      inspectCandidateDir(envJavaHome, 'env:JAVA_HOME');
    }

    // Check PATH for `java.exe` / `java`
    final pathEnv = Platform.environment['PATH'] ?? '';
    final pathSep = os == BlurayHostOs.windows ? ';' : ':';
    final javaExe = os == BlurayHostOs.windows ? 'java.exe' : 'java';
    for (final entry in pathEnv.split(pathSep)) {
      final clean = entry.trim();
      if (clean.isEmpty) continue;
      final bin = File('$clean${Platform.pathSeparator}$javaExe');
      if (bin.existsSync()) {
        try {
          final resolved = File(bin.resolveSymbolicLinksSync());
          final binDir = resolved.parent;
          if (binDir.path.split(RegExp(r'[/\\]')).last.toLowerCase() == 'bin') {
            inspectCandidateDir(binDir.parent.path, 'env:PATH');
          }
        } catch (_) {}
      }
    }

    // OS standard JVM install directories
    if (os == BlurayHostOs.windows) {
      final pf = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
      final localApp = Platform.environment['LOCALAPPDATA'] ?? '';
      for (final root in [
        '$pf\\Eclipse Adoptium',
        '$pf\\AdoptOpenJDK',
        '$pf\\Java',
        '$pf\\Microsoft',
        '$pf\\Zulu',
        '$pf\\Amazon Corretto',
        '$pf\\BellSoft',
        if (localApp.isNotEmpty) '$localApp\\Programs\\Eclipse Adoptium',
      ]) {
        inspectCandidateDir(root, 'system');
      }
    } else if (os == BlurayHostOs.macos) {
      for (final root in const [
        '/Library/Java/JavaVirtualMachines',
        '/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home',
        '/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home',
        '/opt/homebrew/opt/openjdk@11/libexec/openjdk.jdk/Contents/Home',
      ]) {
        inspectCandidateDir(root, 'system');
      }
    } else if (os == BlurayHostOs.linux) {
      inspectCandidateDir('/usr/lib/jvm', 'system');
    }

    return out;
  }

  String? _findJvmLibraryInHome(String homePath, {BlurayHostOs? hostOs}) {
    final os = hostOs ?? BlurayHostOs.current();
    final sep = Platform.pathSeparator;
    final candidates = switch (os) {
      BlurayHostOs.windows => [
        '$homePath${sep}bin${sep}server${sep}jvm.dll',
        '$homePath${sep}jre${sep}bin${sep}server${sep}jvm.dll',
        '$homePath${sep}bin${sep}client${sep}jvm.dll',
        '$homePath${sep}jre${sep}bin${sep}client${sep}jvm.dll',
      ],
      BlurayHostOs.macos => [
        '$homePath${sep}lib${sep}server${sep}libjvm.dylib',
        '$homePath${sep}lib${sep}jli${sep}libjli.dylib',
        '$homePath${sep}jre${sep}lib${sep}server${sep}libjvm.dylib',
      ],
      BlurayHostOs.linux => [
        '$homePath${sep}lib${sep}server${sep}libjvm.so',
        '$homePath${sep}jre${sep}lib${sep}amd64${sep}server${sep}libjvm.so',
        '$homePath${sep}jre${sep}lib${sep}aarch64${sep}server${sep}libjvm.so',
      ],
      BlurayHostOs.android => [
        '$homePath${sep}lib${sep}server${sep}libjvm.so',
        '$homePath${sep}lib${sep}client${sep}libjvm.so',
        '$homePath${sep}lib${sep}aarch64${sep}server${sep}libjvm.so',
        '$homePath${sep}lib${sep}arm${sep}server${sep}libjvm.so',
        '$homePath${sep}jre${sep}lib${sep}aarch64${sep}server${sep}libjvm.so',
        '$homePath${sep}libjvm.so',
      ],
    };
    for (final p in candidates) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  String? _resolveActiveLibmpvPath(
    BlurayMenuSettings settings,
    Directory runtimeBase, {
    String? androidNativeLibDir,
  }) {
    if (settings.customLibmpvPath.trim().isNotEmpty &&
        File(settings.customLibmpvPath.trim()).existsSync()) {
      return settings.customLibmpvPath.trim();
    }
    if (_bootstrappedLibmpvOverride != null &&
        File(_bootstrappedLibmpvOverride!).existsSync()) {
      return _bootstrappedLibmpvOverride;
    }
    if (Platform.isAndroid) {
      if (androidNativeLibDir != null && androidNativeLibDir.trim().isNotEmpty) {
        final mpv = File(
          '${androidNativeLibDir.trim()}${Platform.pathSeparator}libmpv.so',
        );
        if (mpv.existsSync()) return mpv.path;
      }
      return null;
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    final candidates = Platform.isWindows
        ? [
            '$exeDir${sep}libmpv-2.dll',
            '${runtimeBase.path}${sep}libmpv${sep}libmpv-2.dll',
          ]
        : (Platform.isLinux
              ? [
                  '$exeDir/lib/libmpv.so.2',
                  '/usr/lib/x86_64-linux-gnu/libmpv.so.2',
                  '/usr/lib/libmpv.so.2',
                ]
              : [
                  '$exeDir/../Frameworks/Mpv.framework/Mpv',
                  '/opt/homebrew/lib/libmpv.dylib',
                ]);
    for (final p in candidates) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  String? _resolveDefaultAppRuntimeDirSync() {
    final sep = Platform.pathSeparator;
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'];
      if (appData != null && appData.isNotEmpty) {
        return '$appData${sep}dev.fira${sep}fira_player${sep}bluray_runtime';
      }
      final localApp = Platform.environment['LOCALAPPDATA'];
      if (localApp != null && localApp.isNotEmpty) {
        return '$localApp${sep}FiraPlayer${sep}bluray_runtime';
      }
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return '$home/Library/Application Support/dev.fira.firaPlayer/bluray_runtime';
      }
    } else if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_DATA_HOME'];
      final home = Platform.environment['HOME'];
      if (xdg != null && xdg.isNotEmpty) {
        return '$xdg/fira_player/bluray_runtime';
      }
      if (home != null && home.isNotEmpty) {
        return '$home/.local/share/fira_player/bluray_runtime';
      }
    }
    return null;
  }
}
