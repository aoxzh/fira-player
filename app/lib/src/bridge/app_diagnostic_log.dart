// Persistent rotating diagnostic logger for Flutter UI, playback errors, and scans.
//
// Writes timestamped lines to `<appSupportDir>/logs/fira-app.log` (max 2 MiB +
// 1 rotated backup `.1`), sharing the same `logs/` folder as Rust `fira-core.log`.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../rust/api.dart' as rust_api;

/// Singleton non-blocking rotating diagnostic logger (`fira-app.log`).
class AppDiagnosticLog {
  AppDiagnosticLog._();

  static final AppDiagnosticLog instance = AppDiagnosticLog._();

  static const String appLogFileName = 'fira-app.log';
  static const String coreLogFileName = 'fira-core.log';
  static const int maxFileBytes = 2 * 1024 * 1024; // 2 MiB per file

  Directory? _overrideLogDir;
  Directory? _cachedLogDir;
  Future<String> Function()? _rustLogDirProviderOverride;
  Future<Directory> Function()? _fallbackSupportDirProviderOverride;
  Future<void> _writeChain = Future<void>.value();
  bool _hooksInstalled = false;

  /// Overrides the log directory (for unit tests). Pass `null` to reset.
  @visibleForTesting
  void setLogDirectoryOverride(Directory? dir) {
    _overrideLogDir = dir;
    _cachedLogDir = dir;
    _writeChain = Future<void>.value();
  }

  /// Overrides Rust and path_provider resolvers for unit tests.
  @visibleForTesting
  void setLogDirResolversForTest({
    Future<String> Function()? rustLogDirProvider,
    Future<Directory> Function()? fallbackSupportDirProvider,
  }) {
    _overrideLogDir = null;
    _cachedLogDir = null;
    _rustLogDirProviderOverride = rustLogDirProvider;
    _fallbackSupportDirProviderOverride = fallbackSupportDirProvider;
    _writeChain = Future<void>.value();
  }

  /// Exposes cached log directory for unit tests.
  @visibleForTesting
  Directory? get cachedLogDirForTest => _cachedLogDir;

  /// Resolves (and creates if needed) `<appSupportDir>/logs`.
  ///
  /// Only caches the directory permanently once `rust_api.getLogDir()` succeeds
  /// so a pre-Rust boot fallback never pins a stale path.
  Future<Directory?> getLogDir() async {
    if (_overrideLogDir != null) {
      if (!_overrideLogDir!.existsSync()) {
        await _overrideLogDir!.create(recursive: true);
      }
      return _overrideLogDir;
    }
    if (_cachedLogDir != null) {
      if (!_cachedLogDir!.existsSync()) {
        try {
          await _cachedLogDir!.create(recursive: true);
        } catch (_) {}
      }
      return _cachedLogDir;
    }
    final hasTestResolvers =
        _rustLogDirProviderOverride != null ||
        _fallbackSupportDirProviderOverride != null;
    if (!hasTestResolvers &&
        (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST'))) {
      return null;
    }
    try {
      final rustGetter = _rustLogDirProviderOverride ?? rust_api.getLogDir;
      final coreLogs = (await rustGetter().timeout(
        const Duration(seconds: 2),
      )).trim();
      if (coreLogs.isNotEmpty) {
        final logs = Directory(coreLogs);
        if (!logs.existsSync()) {
          await logs.create(recursive: true);
        }
        _cachedLogDir = logs;
        return logs;
      }
    } catch (_) {
      // Fallback to path_provider when native bridge isn't initialized yet.
    }
    try {
      final supportGetter =
          _fallbackSupportDirProviderOverride ?? getApplicationSupportDirectory;
      final support = await supportGetter().timeout(
        const Duration(seconds: 2),
      );
      final logs = Directory('${support.path}${Platform.pathSeparator}logs');
      if (!logs.existsSync()) {
        await logs.create(recursive: true);
      }
      return logs;
    } catch (_) {
      return null;
    }
  }

  /// Installs non-destructive Flutter / platform error hooks once at app boot.
  void installErrorHooks() {
    if (_hooksInstalled) return;
    _hooksInstalled = true;
    final prevFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      unawaited(
        error(
          'FlutterError',
          details.exceptionAsString(),
          details.exception,
          details.stack,
        ),
      );
      prevFlutter?.call(details);
    };
    final prevPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (err, st) {
      unawaited(error('PlatformError', err.toString(), err, st));
      return prevPlatform?.call(err, st) ?? false;
    };
  }

  Future<void> info(String tag, String message) =>
      _enqueue('INFO', tag, message);

  Future<void> warn(String tag, String message) =>
      _enqueue('WARN', tag, message);

  Future<void> error(
    String tag,
    String message, [
    Object? err,
    StackTrace? stack,
  ]) {
    final buf = StringBuffer(message);
    if (err != null && !message.contains(err.toString())) {
      buf.write(' | error=$err');
    }
    if (stack != null) {
      final topFrames = stack.toString().split('\n').take(6).join(' \\ ');
      buf.write(' | stack=$topFrames');
    }
    return _enqueue('ERROR', tag, buf.toString());
  }

  Future<void> _enqueue(String level, String tag, String message) {
    final stamp = DateTime.now().toIso8601String();
    final cleanMsg = message.replaceAll('\r', ' ').replaceAll('\n', ' ');
    final line = '$stamp [$level] [$tag] $cleanMsg\n';
    _writeChain = _writeChain.then((_) => _appendLine(line)).catchError((_) {});
    return _writeChain;
  }

  Future<void> _appendLine(String line) async {
    final dir = await getLogDir();
    if (dir == null) return;
    final file = File('${dir.path}${Platform.pathSeparator}$appLogFileName');
    try {
      if (file.existsSync() && file.lengthSync() >= maxFileBytes) {
        final backup = File('${file.path}.1');
        if (backup.existsSync()) {
          await backup.delete();
        }
        await file.rename(backup.path);
      }
      await file.writeAsString(line, mode: FileMode.append, flush: false);
    } catch (_) {
      // Never throw from diagnostic logging.
    }
  }

  /// Waits for all queued log lines to flush to disk.
  Future<void> flush() => _writeChain;

  /// Reads the trailing [maxChars] from `fira-app.log` and `fira-core.log`.
  Future<String> readCombinedTail({int maxChars = 32000}) async {
    await flush();
    final dir = await getLogDir();
    if (dir == null) return '';
    final buf = StringBuffer();
    for (final name in const [appLogFileName, coreLogFileName]) {
      final f = File('${dir.path}${Platform.pathSeparator}$name');
      if (!f.existsSync()) continue;
      try {
        final raw = await f.readAsString();
        final slice = raw.length > maxChars
            ? raw.substring(raw.length - maxChars)
            : raw;
        buf.writeln('===== $name =====');
        buf.writeln(slice);
      } catch (_) {}
    }
    return buf.toString().trim();
  }

  /// Exports a combined diagnostic text snapshot in the log folder and returns its path.
  Future<String?> exportDiagnosticSnapshot({String? appVersion}) async {
    await flush();
    final dir = await getLogDir();
    if (dir == null) return null;
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final out = File(
      '${dir.path}${Platform.pathSeparator}fira-diagnostics-$stamp.txt',
    );
    final tail = await readCombinedTail(maxChars: 64000);
    final header = StringBuffer()
      ..writeln('Fira Player Diagnostic Bundle')
      ..writeln('Timestamp: ${DateTime.now().toIso8601String()}')
      ..writeln('OS: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}')
      ..writeln('AppVersion: ${appVersion ?? 'unknown'}')
      ..writeln();
    try {
      await out.writeAsString('$header$tail\n', flush: true);
      return out.path;
    } catch (_) {
      return null;
    }
  }

  /// Opens the diagnostic log folder in the native OS file explorer (desktop).
  Future<bool> openLogFolder() async {
    final dir = await getLogDir();
    if (dir == null || kIsWeb) return false;
    try {
      if (Platform.isWindows) {
        await Process.start('explorer.exe', [dir.path]);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [dir.path]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [dir.path]);
        return true;
      }
    } catch (_) {}
    return false;
  }
}
