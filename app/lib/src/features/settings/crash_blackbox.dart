// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Pure-local crash & playback diagnostics blackbox (zero cloud upload).
//
// Captures:
// - Dirty-exit marker (`fira_session_active.flag`) to detect abnormal exits.
// - Strict privacy sanitizer removing URLs, credentials, tokens, IPs, emails,
//   and private user/storage paths before persistence and before export.
// - 40-entry rolling sanitized breadcrumbs persisted across crashes.
// - First-frame `mpv` render snapshot (`vo`, `hwdec`, pixfmt, HDR/DoVi, warnings).
// - Android API 30+ `ApplicationExitInfo` PSS/RSS timeline and sanitized native
//   crash log via MethodChannel `dev.fira.player/crash_blackbox`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

import '../../bridge/app_diagnostic_log.dart';

/// Strict privacy redactor run before persisting diagnostics or exporting reports.
abstract final class CrashBlackboxSanitizer {
  static final RegExp _cookieHeaderRe = RegExp(
    r'''(["']?(?:set-)?cookie["']?\s*[:=]\s*["']?)[^\r\n"'}]+''',
    caseSensitive: false,
  );
  static final RegExp _authHeaderRe = RegExp(
    r'''\b(authorization|proxy-authorization|x-emby-token|x-plex-token|x-media-browser-token)\s*[:=]\s*(?:(?:bearer|basic)\s+)?[^\s"',;&}]+''',
    caseSensitive: false,
  );
  static final RegExp _bearerRe = RegExp(
    r'\b(bearer|basic)\s+[A-Za-z0-9\-._~+/=]{6,}',
    caseSensitive: false,
  );
  static final RegExp _urlRe = RegExp(
    r'''\b(https?|rtsp|rtmps?|smb|webdavs?|davs?|sftp|ftps?|nfs|wss?|file|fira)://[^\s'"<>)\]]+''',
    caseSensitive: false,
  );
  static final RegExp _secretKvRe = RegExp(
    r'''(["']?(?:password|passwd|pwd|pass|token|access_token|refresh_token|api_?key|tmdb_?key|secret|client_secret|sig|signature|session|sid|credential)["']?\s*[:=]\s*["']?)[^\s"',;&}]+''',
    caseSensitive: false,
  );
  static final RegExp _jwtRe = RegExp(
    r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{6,}\b',
  );
  static final RegExp _prefixedTokenRe = RegExp(
    r'\b(?:sk|pk|gh[pousr]|pat)[-_][A-Za-z0-9_-]{16,}\b',
    caseSensitive: false,
  );
  static final RegExp _emailRe = RegExp(
    r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b',
  );
  static final RegExp _winUserPathRe = RegExp(
    r'''[A-Za-z]:[/\\]Users[/\\][^/\\\s'"<>)]+''',
    caseSensitive: false,
  );
  static final RegExp _unixUserPathRe = RegExp(
    r'''/(?:Users|home)/[^/\s'"<>)]+''',
  );
  static final RegExp _androidStoragePathRe = RegExp(
    r'''/(?:storage/emulated/\d+|sdcard|data/user/\d+/[^/\s'"<>)]+|data/data/[^/\s'"<>)]+)''',
  );
  static final RegExp _ipv4Re = RegExp(
    r'\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b',
  );
  static final RegExp _ipv6Re = RegExp(
    r'(?<![A-Za-z0-9_:])(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,6}:(?:[0-9a-fA-F]{1,4}:){0,5}(?:\d{1,3}\.){3}\d{1,3}|::(?:[fF]{4}:)?(?:\d{1,3}\.){3}\d{1,3}|(?:[0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4}){0,5}|::(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4}){0,5}:)?[0-9a-fA-F]{1,4})(?![A-Za-z0-9_:])',
  );
  static final RegExp _hexTokenRe = RegExp(
    r'(?<![A-Za-z0-9_/-])[A-Fa-f0-9]{32,}(?![A-Za-z0-9_/-])',
  );

  /// Redacts URLs, credentials, headers, tokens, emails, IPs, and private paths.
  static String sanitize(String input) {
    if (input.isEmpty) return input;
    var out = input;
    out = out.replaceAllMapped(
      _cookieHeaderRe,
      (m) => '${m.group(1)}[REDACTED]',
    );
    out = out.replaceAllMapped(
      _authHeaderRe,
      (m) => '${m.group(1)}=[REDACTED]',
    );
    out = out.replaceAllMapped(
      _bearerRe,
      (m) => '${m.group(1)} [REDACTED]',
    );
    out = out.replaceAllMapped(
      _urlRe,
      (m) => '${(m.group(1) ?? 'url').toLowerCase()}://[REDACTED]',
    );
    out = out.replaceAllMapped(
      _secretKvRe,
      (m) => '${m.group(1)}[REDACTED]',
    );
    out = out.replaceAll(_jwtRe, '[TOKEN_REDACTED]');
    out = out.replaceAll(_prefixedTokenRe, '[TOKEN_REDACTED]');
    out = out.replaceAll(_emailRe, '[EMAIL_REDACTED]');
    out = out.replaceAll(_winUserPathRe, '[USER_PATH]');
    out = out.replaceAll(_unixUserPathRe, '[USER_PATH]');
    out = out.replaceAll(_androidStoragePathRe, '[APP_PATH]');
    out = out.replaceAll(_ipv6Re, '[IP_REDACTED]');
    out = out.replaceAll(_ipv4Re, '[IP_REDACTED]');
    out = out.replaceAll(_hexTokenRe, '[TOKEN_REDACTED]');
    return out;
  }
}

/// Previous session exit classification derived from `fira_session_active.flag`.
enum CrashExitStatus {
  normal,
  abnormal,
}

/// Single sanitized rolling breadcrumb entry.
@immutable
class CrashBreadcrumb {
  const CrashBreadcrumb({
    required this.timestampIso,
    required this.category,
    required this.message,
  });

  final String timestampIso;
  final String category;
  final String message;

  Map<String, Object?> toJson() => {
    'ts': timestampIso,
    'cat': category,
    'msg': message,
  };

  factory CrashBreadcrumb.fromJson(Map<String, dynamic> json) =>
      CrashBreadcrumb(
        timestampIso: (json['ts'] ?? '').toString(),
        category: CrashBlackboxSanitizer.sanitize((json['cat'] ?? '').toString()),
        message: CrashBlackboxSanitizer.sanitize((json['msg'] ?? '').toString()),
      );
}

/// Sanitized `mpv` first-frame render snapshot.
@immutable
class MpvRenderSnapshot {
  const MpvRenderSnapshot({
    required this.vo,
    required this.hwdec,
    this.hwdecCurrent,
    this.pixelFormat,
    this.videoCodec,
    this.width,
    this.height,
    this.fps,
    this.colorPrimaries,
    this.colorTransfer,
    this.doviProfile,
    this.hdrActive = false,
    this.capturedAtIso,
    this.renderWarnings = const <String>[],
  });

  final String vo;
  final String hwdec;
  final String? hwdecCurrent;
  final String? pixelFormat;
  final String? videoCodec;
  final int? width;
  final int? height;
  final double? fps;
  final String? colorPrimaries;
  final String? colorTransfer;
  final int? doviProfile;
  final bool hdrActive;
  final String? capturedAtIso;
  final List<String> renderWarnings;

  MpvRenderSnapshot sanitized() => MpvRenderSnapshot(
    vo: CrashBlackboxSanitizer.sanitize(vo),
    hwdec: CrashBlackboxSanitizer.sanitize(hwdec),
    hwdecCurrent: hwdecCurrent == null
        ? null
        : CrashBlackboxSanitizer.sanitize(hwdecCurrent!),
    pixelFormat: pixelFormat == null
        ? null
        : CrashBlackboxSanitizer.sanitize(pixelFormat!),
    videoCodec: videoCodec == null
        ? null
        : CrashBlackboxSanitizer.sanitize(videoCodec!),
    width: width,
    height: height,
    fps: fps,
    colorPrimaries: colorPrimaries == null
        ? null
        : CrashBlackboxSanitizer.sanitize(colorPrimaries!),
    colorTransfer: colorTransfer == null
        ? null
        : CrashBlackboxSanitizer.sanitize(colorTransfer!),
    doviProfile: doviProfile,
    hdrActive: hdrActive,
    capturedAtIso:
        capturedAtIso ?? DateTime.now().toUtc().toIso8601String(),
    renderWarnings: renderWarnings
        .take(10)
        .map(CrashBlackboxSanitizer.sanitize)
        .toList(growable: false),
  );

  Map<String, Object?> toJson() => {
    'vo': vo,
    'hwdec': hwdec,
    if (hwdecCurrent != null) 'hwdecCurrent': hwdecCurrent,
    if (pixelFormat != null) 'pixelFormat': pixelFormat,
    if (videoCodec != null) 'videoCodec': videoCodec,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (fps != null) 'fps': fps,
    if (colorPrimaries != null) 'colorPrimaries': colorPrimaries,
    if (colorTransfer != null) 'colorTransfer': colorTransfer,
    if (doviProfile != null) 'doviProfile': doviProfile,
    'hdrActive': hdrActive,
    if (capturedAtIso != null) 'capturedAtIso': capturedAtIso,
    if (renderWarnings.isNotEmpty) 'renderWarnings': renderWarnings,
  };

  factory MpvRenderSnapshot.fromJson(Map<String, dynamic> json) {
    final warningsRaw = json['renderWarnings'];
    final warnings = warningsRaw is List
        ? warningsRaw.map((e) => e.toString()).toList(growable: false)
        : const <String>[];
    return MpvRenderSnapshot(
      vo: (json['vo'] ?? '').toString(),
      hwdec: (json['hwdec'] ?? '').toString(),
      hwdecCurrent: json['hwdecCurrent']?.toString(),
      pixelFormat: json['pixelFormat']?.toString(),
      videoCodec: json['videoCodec']?.toString(),
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      fps: (json['fps'] as num?)?.toDouble(),
      colorPrimaries: json['colorPrimaries']?.toString(),
      colorTransfer: json['colorTransfer']?.toString(),
      doviProfile: (json['doviProfile'] as num?)?.toInt(),
      hdrActive: json['hdrActive'] == true,
      capturedAtIso: json['capturedAtIso']?.toString(),
      renderWarnings: warnings,
    ).sanitized();
  }
}

/// Android API 30+ `ApplicationExitInfo` summary record.
@immutable
class AndroidExitRecord {
  const AndroidExitRecord({
    required this.reason,
    required this.reasonCode,
    required this.status,
    required this.importance,
    required this.pssKb,
    required this.rssKb,
    required this.timestampMs,
    this.description,
    this.processName,
  });

  final String reason;
  final int reasonCode;
  final int status;
  final int importance;
  final int pssKb;
  final int rssKb;
  final int timestampMs;
  final String? description;
  final String? processName;

  double get pssMb => pssKb / 1024.0;
  double get rssMb => rssKb / 1024.0;

  bool get isAbnormal =>
      reason == 'LOW_MEMORY' ||
      reason == 'CRASH' ||
      reason == 'CRASH_NATIVE' ||
      reason == 'ANR' ||
      reason == 'SIGNALED' ||
      reason == 'EXCESSIVE_RESOURCE_USAGE' ||
      reason == 'INITIALIZATION_FAILURE';

  factory AndroidExitRecord.fromMap(Map<Object?, Object?> map) {
    final desc = map['description']?.toString();
    final proc = map['processName']?.toString();
    return AndroidExitRecord(
      reason: CrashBlackboxSanitizer.sanitize(
        (map['reason'] ?? 'UNKNOWN').toString(),
      ),
      reasonCode: (map['reasonCode'] as num?)?.toInt() ?? 0,
      status: (map['status'] as num?)?.toInt() ?? 0,
      importance: (map['importance'] as num?)?.toInt() ?? 0,
      pssKb: (map['pssKb'] as num?)?.toInt() ?? 0,
      rssKb: (map['rssKb'] as num?)?.toInt() ?? 0,
      timestampMs: (map['timestampMs'] as num?)?.toInt() ?? 0,
      description: desc == null || desc.isEmpty
          ? null
          : CrashBlackboxSanitizer.sanitize(desc),
      processName: proc == null || proc.isEmpty
          ? null
          : CrashBlackboxSanitizer.sanitize(proc),
    );
  }
}

/// Complete snapshot rendered in the diagnostics modal and QR Markdown export.
@immutable
class CrashBlackboxReportData {
  const CrashBlackboxReportData({
    required this.exitStatus,
    required this.previousSessionStartedAtIso,
    required this.breadcrumbs,
    required this.exitHistory,
    this.lastRenderSnapshot,
    this.nativeCrashLog,
    this.combinedLogTail = '',
    this.logDirPath,
  });

  final CrashExitStatus exitStatus;
  final String? previousSessionStartedAtIso;
  final List<CrashBreadcrumb> breadcrumbs;
  final List<AndroidExitRecord> exitHistory;
  final MpvRenderSnapshot? lastRenderSnapshot;
  final String? nativeCrashLog;
  final String combinedLogTail;
  final String? logDirPath;

  bool get hasAbnormalSignal =>
      exitStatus == CrashExitStatus.abnormal ||
      (nativeCrashLog != null && nativeCrashLog!.trim().isNotEmpty) ||
      exitHistory.any((r) => r.isAbnormal);
}

/// Local-only crash & playback diagnostics blackbox singleton.
class CrashBlackbox {
  CrashBlackbox({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(methodChannelName);

  static final CrashBlackbox instance = CrashBlackbox();

  static const String methodChannelName = 'dev.fira.player/crash_blackbox';
  static const String dirtyFlagFileName = 'fira_session_active.flag';
  static const String stateFileName = 'fira_blackbox_state.json';
  static const int maxBreadcrumbs = 40;
  static const int maxBreadcrumbMessageChars = 240;

  static const Set<int> normalAndroidExitReasonCodes = {
    1, // EXIT_SELF
    10, // USER_REQUESTED
    11, // USER_STOPPED
  };
  static const Set<String> normalAndroidExitReasonLabels = {
    'EXIT_SELF',
    'USER_REQUESTED',
    'USER_STOPPED',
  };

  /// Reconciles a dirty-session flag against Android API 30+ `ApplicationExitInfo`
  /// so normal user swipe-away (`USER_REQUESTED`), force-stop (`USER_STOPPED`),
  /// or `EXIT_SELF` terminations do not falsely report `ABNORMAL`.
  static CrashExitStatus reconcileExitStatusWithAndroidHistory({
    required CrashExitStatus dirtyFlagStatus,
    required List<AndroidExitRecord> exitHistory,
    String? previousSessionStartedAtIso,
  }) {
    if (dirtyFlagStatus != CrashExitStatus.abnormal || exitHistory.isEmpty) {
      return dirtyFlagStatus;
    }
    var latest = exitHistory.first;
    for (final rec in exitHistory.skip(1)) {
      if (rec.timestampMs > latest.timestampMs) {
        latest = rec;
      }
    }
    if (previousSessionStartedAtIso != null &&
        previousSessionStartedAtIso.isNotEmpty &&
        latest.timestampMs > 0) {
      final startedMs = DateTime.tryParse(
        previousSessionStartedAtIso,
      )?.millisecondsSinceEpoch;
      if (startedMs != null && latest.timestampMs + 60000 < startedMs) {
        // Exit record predates the previous session; keep dirty-flag verdict.
        return dirtyFlagStatus;
      }
    }
    final upper = latest.reason.trim().toUpperCase();
    if (normalAndroidExitReasonCodes.contains(latest.reasonCode) ||
        normalAndroidExitReasonLabels.contains(upper)) {
      return CrashExitStatus.normal;
    }
    return dirtyFlagStatus;
  }

  final MethodChannel _channel;
  Directory? _overrideDir;
  Directory? _lastResolvedDir;
  Directory? _flagFileDir;
  Future<void> _ioChain = Future<void>.value();

  CrashExitStatus _lastExitStatus = CrashExitStatus.normal;
  String? _previousSessionStartedAtIso;
  String? _appVersion;
  final List<CrashBreadcrumb> _breadcrumbs = <CrashBreadcrumb>[];
  MpvRenderSnapshot? _lastRenderSnapshot;
  bool _sessionStarted = false;
  bool _flagArmed = false;

  CrashExitStatus get lastExitStatus => _lastExitStatus;
  String? get previousSessionStartedAtIso => _previousSessionStartedAtIso;
  List<CrashBreadcrumb> get breadcrumbs => List.unmodifiable(_breadcrumbs);
  MpvRenderSnapshot? get lastRenderSnapshot => _lastRenderSnapshot;
  bool get isSessionStarted => _sessionStarted;
  bool get isFlagArmed => _flagArmed;

  @visibleForTesting
  void setDirectoryOverride(Directory? dir) {
    _overrideDir = dir;
    _lastResolvedDir = dir;
    _flagFileDir = null;
    _ioChain = Future<void>.value();
    _breadcrumbs.clear();
    _lastRenderSnapshot = null;
    _lastExitStatus = CrashExitStatus.normal;
    _previousSessionStartedAtIso = null;
    _appVersion = null;
    _sessionStarted = false;
    _flagArmed = false;
  }

  Future<Directory?> _resolveDir() async {
    if (_overrideDir != null) {
      if (!_overrideDir!.existsSync()) {
        await _overrideDir!.create(recursive: true);
      }
      _lastResolvedDir = _overrideDir;
      return _overrideDir;
    }
    final dir = await AppDiagnosticLog.instance.getLogDir();
    if (dir != null) {
      _lastResolvedDir = dir;
    }
    return dir;
  }

  String _encodeFlagPayload({String? appVersion}) => jsonEncode({
    'startedAt': DateTime.now().toUtc().toIso8601String(),
    if (appVersion != null)
      'version': CrashBlackboxSanitizer.sanitize(appVersion),
    'platform': kIsWeb ? 'web' : Platform.operatingSystem,
  });

  void _deleteFlagSyncInDir(Directory? dir) {
    if (dir == null) return;
    final flagFile = File('${dir.path}${Platform.pathSeparator}$dirtyFlagFileName');
    try {
      if (flagFile.existsSync()) {
        flagFile.deleteSync();
      }
    } catch (_) {}
  }

  Future<void> _writeFlagInDir(Directory dir, {String? appVersion}) async {
    final flagFile = File('${dir.path}${Platform.pathSeparator}$dirtyFlagFileName');
    try {
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      await flagFile.writeAsString(
        _encodeFlagPayload(appVersion: appVersion),
        flush: true,
      );
      _flagFileDir = dir;
      _flagArmed = true;
    } catch (_) {
      // Never block lifecycle transitions on diagnostic persistence.
    }
  }

  /// Checks for a stale dirty-exit flag, restores prior breadcrumbs & snapshot,
  /// reconciles against Android API 30+ `ApplicationExitInfo` when available,
  /// and arms a fresh `fira_session_active.flag` for the current session.
  Future<CrashExitStatus> beginSession({String? appVersion}) async {
    await _ioChain;
    _appVersion = appVersion;
    final dir = await _resolveDir();
    if (dir == null) {
      _sessionStarted = true;
      return _lastExitStatus;
    }

    final flagFile = File('${dir.path}${Platform.pathSeparator}$dirtyFlagFileName');
    if (flagFile.existsSync()) {
      _lastExitStatus = CrashExitStatus.abnormal;
      try {
        final raw = await flagFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _previousSessionStartedAtIso = decoded['startedAt']?.toString();
        }
      } catch (_) {
        _previousSessionStartedAtIso = null;
      }
      if (!kIsWeb && (Platform.isAndroid || _overrideDir != null)) {
        try {
          final exits = await fetchAndroidExitHistory();
          _lastExitStatus = reconcileExitStatusWithAndroidHistory(
            dirtyFlagStatus: _lastExitStatus,
            exitHistory: exits,
            previousSessionStartedAtIso: _previousSessionStartedAtIso,
          );
        } catch (_) {}
      }
    } else {
      _lastExitStatus = CrashExitStatus.normal;
      _previousSessionStartedAtIso = null;
    }

    await _loadState(dir);
    await _writeFlagInDir(dir, appVersion: appVersion);
    _sessionStarted = true;
    return _lastExitStatus;
  }

  /// Disarms `fira_session_active.flag` when the app enters `paused` so normal
  /// mobile/TV swipe-away or OS background reclaim never triggers a false
  /// `ABNORMAL EXIT` banner on next launch.
  Future<void> onAppPaused() async {
    if (!_sessionStarted) return;
    _flagArmed = false;
    // Remove flag synchronously first so sudden OS process kill after `paused`
    // cannot leave a stale dirty flag behind.
    _deleteFlagSyncInDir(_flagFileDir);
    if (_lastResolvedDir?.path != _flagFileDir?.path) {
      _deleteFlagSyncInDir(_lastResolvedDir);
    }
    await _ioChain;
    final dir = await _resolveDir();
    if (dir == null) return;
    await _persistState(dir);
    _deleteFlagSyncInDir(dir);
    if (_flagFileDir != null && _flagFileDir!.path != dir.path) {
      _deleteFlagSyncInDir(_flagFileDir);
    }
  }

  /// Re-arms `fira_session_active.flag` when returning to foreground (`resumed`).
  Future<void> onAppResumed() async {
    if (!_sessionStarted) return;
    await _ioChain;
    final dir = await _resolveDir();
    if (dir == null) return;
    if (_flagFileDir != null && _flagFileDir!.path != dir.path) {
      _deleteFlagSyncInDir(_flagFileDir);
    }
    await _writeFlagInDir(dir, appVersion: _appVersion);
  }

  /// Removes `fira_session_active.flag` on clean shutdown or detached exit.
  Future<void> endSessionCleanly() async {
    _flagArmed = false;
    _sessionStarted = false;
    _deleteFlagSyncInDir(_flagFileDir);
    if (_lastResolvedDir?.path != _flagFileDir?.path) {
      _deleteFlagSyncInDir(_lastResolvedDir);
    }
    await _ioChain;
    final dir = await _resolveDir();
    if (dir == null) return;
    await _persistState(dir);
    _deleteFlagSyncInDir(dir);
    if (_flagFileDir != null && _flagFileDir!.path != dir.path) {
      _deleteFlagSyncInDir(_flagFileDir);
    }
    _flagFileDir = null;
  }

  /// Records a sanitized breadcrumb (rolling cap of [maxBreadcrumbs] = 40).
  Future<void> recordBreadcrumb(String category, String message) {
    final cleanCat = CrashBlackboxSanitizer.sanitize(
      category.replaceAll('\r', ' ').replaceAll('\n', ' ').trim(),
    );
    var cleanMsg = CrashBlackboxSanitizer.sanitize(
      message.replaceAll('\r', ' ').replaceAll('\n', ' ').trim(),
    );
    if (cleanMsg.length > maxBreadcrumbMessageChars) {
      cleanMsg = cleanMsg.substring(0, maxBreadcrumbMessageChars);
    }
    _breadcrumbs.add(
      CrashBreadcrumb(
        timestampIso: DateTime.now().toUtc().toIso8601String(),
        category: cleanCat.isEmpty ? 'app' : cleanCat,
        message: cleanMsg,
      ),
    );
    while (_breadcrumbs.length > maxBreadcrumbs) {
      _breadcrumbs.removeAt(0);
    }
    _ioChain = _ioChain.then((_) async {
      final dir = await _resolveDir();
      if (dir != null) await _persistState(dir);
    }).catchError((_) {});
    return _ioChain;
  }

  /// Records a sanitized `mpv` first-frame render snapshot.
  Future<void> recordRenderSnapshot(MpvRenderSnapshot snapshot) {
    _lastRenderSnapshot = snapshot.sanitized();
    _ioChain = _ioChain.then((_) async {
      final dir = await _resolveDir();
      if (dir != null) await _persistState(dir);
    }).catchError((_) {});
    return _ioChain;
  }

  /// Reads Android API 30+ `ApplicationExitInfo` history (empty elsewhere).
  Future<List<AndroidExitRecord>> fetchAndroidExitHistory() async {
    if (kIsWeb || !Platform.isAndroid) {
      if (_overrideDir == null) return const <AndroidExitRecord>[];
    }
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('getExitHistory');
      if (raw == null) return const <AndroidExitRecord>[];
      return raw
          .whereType<Map<Object?, Object?>>()
          .map(AndroidExitRecord.fromMap)
          .toList(growable: false);
    } on MissingPluginException {
      return const <AndroidExitRecord>[];
    } on PlatformException {
      return const <AndroidExitRecord>[];
    }
  }

  /// Reads the sanitized native JVM crash log (null on non-Android or empty).
  Future<String?> fetchNativeCrashLog() async {
    if (kIsWeb || !Platform.isAndroid) {
      if (_overrideDir == null) return null;
    }
    try {
      final raw = await _channel.invokeMethod<String>('getNativeCrashLog');
      if (raw == null || raw.trim().isEmpty) return null;
      return CrashBlackboxSanitizer.sanitize(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Clears breadcrumbs, render snapshot, native crash log, and rotated app/core logs.
  Future<void> clearAllLogs() async {
    await _ioChain;
    await AppDiagnosticLog.instance.flush();
    _breadcrumbs.clear();
    _lastRenderSnapshot = null;
    _lastExitStatus = CrashExitStatus.normal;
    _previousSessionStartedAtIso = null;

    final dir = await _resolveDir();
    if (dir != null) {
      for (final name in const [
        stateFileName,
        AppDiagnosticLog.appLogFileName,
        '${AppDiagnosticLog.appLogFileName}.1',
        AppDiagnosticLog.coreLogFileName,
        '${AppDiagnosticLog.coreLogFileName}.1',
      ]) {
        await _deleteOrTruncateFile(
          File('${dir.path}${Platform.pathSeparator}$name'),
        );
      }
      if (!_sessionStarted) {
        final flag = File('${dir.path}${Platform.pathSeparator}$dirtyFlagFileName');
        await _deleteOrTruncateFile(flag, truncateOnFailure: false);
      }
    }

    if (!kIsWeb && (Platform.isAndroid || _overrideDir != null)) {
      try {
        await _channel.invokeMethod<bool>('clearNativeCrashLog');
      } on MissingPluginException {
        // Ignore on desktop / unmounted channel.
      } on PlatformException {
        // Ignore channel failures during clear.
      }
    }
  }

  Future<void> _deleteOrTruncateFile(
    File file, {
    bool truncateOnFailure = true,
  }) async {
    if (!file.existsSync()) return;
    try {
      await file.delete();
      return;
    } catch (_) {
      // On Windows, open file handles (e.g. Rust fira-core.log) block unlink;
      // fall back to truncating the file in place so stale logs are wiped.
      if (!truncateOnFailure) return;
      try {
        if (file.existsSync()) {
          await file.writeAsString('', mode: FileMode.write, flush: true);
        }
      } catch (_) {}
    }
  }

  /// Collects local report data for display and Markdown export.
  Future<CrashBlackboxReportData> collectReport({
    int maxLogChars = 16000,
    bool includeNativeChannel = true,
  }) async {
    await _ioChain;
    final dir = await _resolveDir();
    String tail = '';
    if (_overrideDir != null) {
      tail = await _readDirLogTail(_overrideDir!, maxLogChars);
    } else {
      tail = await AppDiagnosticLog.instance.readCombinedTail(
        maxChars: maxLogChars,
      );
    }
    final sanitizedTail = CrashBlackboxSanitizer.sanitize(tail);
    final exits = includeNativeChannel
        ? await fetchAndroidExitHistory()
        : const <AndroidExitRecord>[];
    final nativeCrash = includeNativeChannel
        ? await fetchNativeCrashLog()
        : null;
    final reconciledExitStatus = reconcileExitStatusWithAndroidHistory(
      dirtyFlagStatus: _lastExitStatus,
      exitHistory: exits,
      previousSessionStartedAtIso: _previousSessionStartedAtIso,
    );
    return CrashBlackboxReportData(
      exitStatus: reconciledExitStatus,
      previousSessionStartedAtIso: _previousSessionStartedAtIso,
      breadcrumbs: List.unmodifiable(_breadcrumbs),
      exitHistory: exits,
      lastRenderSnapshot: _lastRenderSnapshot,
      nativeCrashLog: nativeCrash,
      combinedLogTail: sanitizedTail,
      logDirPath: dir?.path,
    );
  }

  /// Formats a zero-cloud, fully sanitized Markdown diagnostic report.
  String buildMarkdownReport(
    CrashBlackboxReportData data, {
    required String appVersion,
    int? proxyPort,
  }) {
    final osLabel = kIsWeb ? 'Web' : Platform.operatingSystem.toUpperCase();
    final buf = StringBuffer()
      ..writeln('# Fira Player Diagnostics Report')
      ..writeln()
      ..writeln('- Version: `v$appVersion`')
      ..writeln('- Platform: `$osLabel`')
      ..writeln('- Generated: `${DateTime.now().toUtc().toIso8601String()}`')
      ..writeln(
        '- Previous Exit: `${data.exitStatus == CrashExitStatus.abnormal ? 'ABNORMAL (dirty flag)' : 'NORMAL'}`',
      );
    if (data.previousSessionStartedAtIso != null &&
        data.previousSessionStartedAtIso!.isNotEmpty) {
      buf.writeln(
        '- Prior Session Started: `${CrashBlackboxSanitizer.sanitize(data.previousSessionStartedAtIso!)}`',
      );
    }
    if (proxyPort != null) {
      buf.writeln('- Loopback Proxy Port: `$proxyPort`');
    }
    buf.writeln();

    if (data.exitHistory.isNotEmpty) {
      buf.writeln('## Android Process Exit History');
      buf.writeln();
      buf.writeln('| Time (UTC) | Reason | PSS (MB) | RSS (MB) | Detail |');
      buf.writeln('| --- | --- | ---: | ---: | --- |');
      for (final rec in data.exitHistory) {
        final ts = rec.timestampMs > 0
            ? DateTime.fromMillisecondsSinceEpoch(rec.timestampMs, isUtc: true)
                .toIso8601String()
            : '-';
        final detail = (rec.description ?? '-').replaceAll('|', '/');
        buf.writeln(
          '| `$ts` | `${rec.reason}` | ${rec.pssMb.toStringAsFixed(1)} | ${rec.rssMb.toStringAsFixed(1)} | $detail |',
        );
      }
      buf.writeln();
    }

    if (data.lastRenderSnapshot != null) {
      final s = data.lastRenderSnapshot!;
      buf
        ..writeln('## mpv First-Frame Render Snapshot')
        ..writeln()
        ..writeln('- vo: `${s.vo}`')
        ..writeln('- hwdec: `${s.hwdec}` (current: `${s.hwdecCurrent ?? 'n/a'}`)')
        ..writeln('- pixelFormat: `${s.pixelFormat ?? 'n/a'}`')
        ..writeln('- codec: `${s.videoCodec ?? 'n/a'}`')
        ..writeln(
          '- resolution: `${s.width ?? 0}x${s.height ?? 0}` @ `${s.fps?.toStringAsFixed(2) ?? 'n/a'}` fps',
        )
        ..writeln(
          '- color: `${s.colorPrimaries ?? 'n/a'}` / `${s.colorTransfer ?? 'n/a'}` (hdr=${s.hdrActive}, dovi=${s.doviProfile ?? 'none'})',
        );
      if (s.renderWarnings.isNotEmpty) {
        buf.writeln('- warnings:');
        for (final w in s.renderWarnings) {
          buf.writeln('  - $w');
        }
      }
      buf.writeln();
    }

    if (data.breadcrumbs.isNotEmpty) {
      buf.writeln('## Breadcrumbs (${data.breadcrumbs.length})');
      buf.writeln();
      for (final b in data.breadcrumbs) {
        buf.writeln('- `${b.timestampIso}` [${b.category}] ${b.message}');
      }
      buf.writeln();
    }

    if (data.nativeCrashLog != null && data.nativeCrashLog!.trim().isNotEmpty) {
      buf
        ..writeln('## Native Crash Log')
        ..writeln()
        ..writeln('```text')
        ..writeln(CrashBlackboxSanitizer.sanitize(data.nativeCrashLog!.trim()))
        ..writeln('```')
        ..writeln();
    }

    if (data.combinedLogTail.trim().isNotEmpty) {
      buf
        ..writeln('## Log Tail (Sanitized)')
        ..writeln()
        ..writeln('```text')
        ..writeln(CrashBlackboxSanitizer.sanitize(data.combinedLogTail.trim()))
        ..writeln('```');
    }

    return CrashBlackboxSanitizer.sanitize(buf.toString().trim());
  }

  Future<void> _loadState(Directory dir) async {
    final file = File('${dir.path}${Platform.pathSeparator}$stateFileName');
    if (!file.existsSync()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      final bcRaw = decoded['breadcrumbs'];
      if (bcRaw is List) {
        _breadcrumbs
          ..clear()
          ..addAll(
            bcRaw
                .whereType<Map<String, dynamic>>()
                .map(CrashBreadcrumb.fromJson),
          );
        while (_breadcrumbs.length > maxBreadcrumbs) {
          _breadcrumbs.removeAt(0);
        }
      }
      final snapRaw = decoded['renderSnapshot'];
      if (snapRaw is Map<String, dynamic>) {
        _lastRenderSnapshot = MpvRenderSnapshot.fromJson(snapRaw);
      }
    } catch (_) {
      // Ignore corrupt diagnostic state file safely.
    }
  }

  Future<void> _persistState(Directory dir) async {
    final file = File('${dir.path}${Platform.pathSeparator}$stateFileName');
    final encoded = jsonEncode({
      'breadcrumbs': _breadcrumbs.map((b) => b.toJson()).toList(growable: false),
      if (_lastRenderSnapshot != null)
        'renderSnapshot': _lastRenderSnapshot!.toJson(),
    });
    try {
      await file.writeAsString(encoded, flush: false);
    } catch (_) {}
  }

  Future<String> _readDirLogTail(Directory dir, int maxChars) async {
    final buf = StringBuffer();
    for (final name in const [
      AppDiagnosticLog.appLogFileName,
      AppDiagnosticLog.coreLogFileName,
    ]) {
      final f = File('${dir.path}${Platform.pathSeparator}$name');
      if (!f.existsSync()) continue;
      try {
        final raw = await f.readAsString();
        final slice =
            raw.length > maxChars ? raw.substring(raw.length - maxChars) : raw;
        buf.writeln('===== $name =====');
        buf.writeln(slice);
      } catch (_) {}
    }
    return buf.toString().trim();
  }
}
