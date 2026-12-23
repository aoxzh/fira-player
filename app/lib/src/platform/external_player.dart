// 外部播放器逃生舱（PLY-12）。
//
// 支持按操作系统检测常见外部播放器（Windows: mpv / PotPlayer / VLC；
// macOS: IINA / mpv / VLC；Linux: mpv / VLC；Android: MX Player / VLC / 系统选择器）
// 以及自定义可执行文件路径。
// 安全红线：绝不使用 Shell 字符串拼接或 `runInShell: true`；拒绝 NUL/换行注入、
// 危险 URI Scheme 与伪装 CLI 开关的参数注入。

import 'dart:io';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

/// 外部播放器支持的操作系统分类。
enum ExternalPlayerPlatform {
  windows,
  macos,
  linux,
  android,
  ios,
  other;

  static ExternalPlayerPlatform get current {
    if (Platform.isWindows) return ExternalPlayerPlatform.windows;
    if (Platform.isMacOS) return ExternalPlayerPlatform.macos;
    if (Platform.isLinux) return ExternalPlayerPlatform.linux;
    if (Platform.isAndroid) return ExternalPlayerPlatform.android;
    if (Platform.isIOS) return ExternalPlayerPlatform.ios;
    return ExternalPlayerPlatform.other;
  }
}

/// 内置支持的外部播放器标识。
enum ExternalPlayerId {
  mpv,
  potPlayer,
  vlc,
  iina,
  mxPlayer,
  systemChooser,
  custom,
}

/// 启动失败的结构化错误码。
enum ExternalPlayerErrorCode {
  invalidTarget,
  invalidSubtitle,
  invalidExecutable,
  playerNotFound,
  unsupportedPlatform,
  launchFailed,
}

/// 外部播放器静态描述信息。
@immutable
class ExternalPlayerDescriptor {
  const ExternalPlayerDescriptor({
    required this.id,
    required this.displayName,
    required this.platforms,
    this.candidateExecutables = const [],
    this.supportsSubtitles = true,
    this.isAndroidIntent = false,
    this.androidPackage,
  });

  /// 构造自定义可执行文件描述。
  factory ExternalPlayerDescriptor.custom(
    String executablePath, {
    String? displayName,
  }) {
    final trimmed = executablePath.trim();
    final inferred = trimmed.isEmpty
        ? 'Custom Player'
        : trimmed.split(RegExp(r'[/\\]')).last;
    return ExternalPlayerDescriptor(
      id: ExternalPlayerId.custom,
      displayName: (displayName != null && displayName.trim().isNotEmpty)
          ? displayName.trim()
          : inferred,
      platforms: const [
        ExternalPlayerPlatform.windows,
        ExternalPlayerPlatform.macos,
        ExternalPlayerPlatform.linux,
      ],
      candidateExecutables: trimmed.isEmpty ? const [] : [trimmed],
      supportsSubtitles: false,
    );
  }

  final ExternalPlayerId id;
  final String displayName;
  final List<ExternalPlayerPlatform> platforms;
  final List<String> candidateExecutables;
  final bool supportsSubtitles;
  final bool isAndroidIntent;
  final String? androidPackage;
}

/// 已检测到的外部播放器状态。
@immutable
class DetectedExternalPlayer {
  const DetectedExternalPlayer({
    required this.descriptor,
    required this.resolvedExecutable,
    required this.isAvailable,
  });

  final ExternalPlayerDescriptor descriptor;
  final String resolvedExecutable;
  final bool isAvailable;
}

/// 启动外部播放器的输入请求。
@immutable
class ExternalPlayerLaunchRequest {
  const ExternalPlayerLaunchRequest({
    required this.mediaTarget,
    this.subtitlePath,
    this.title,
  });

  final String mediaTarget;
  final String? subtitlePath;
  final String? title;
}

/// Android Intent 调起载荷（经 MethodChannel 传递，不经过 Shell）。
@immutable
class ExternalPlayerIntentPayload {
  const ExternalPlayerIntentPayload({
    required this.action,
    required this.uri,
    required this.mimeType,
    this.packageName,
    this.subtitleUri,
    this.title,
  });

  final String action;
  final String uri;
  final String mimeType;
  final String? packageName;
  final String? subtitleUri;
  final String? title;

  Map<String, Object?> toMap() => <String, Object?>{
    'action': action,
    'uri': uri,
    'mimeType': mimeType,
    'packageName': packageName,
    'subtitleUri': subtitleUri,
    'title': title,
  };
}

/// 安全构造出的待执行命令（桌面进程参数数组或 Android Intent）。
@immutable
class ExternalPlayerCommand {
  const ExternalPlayerCommand({
    required this.playerId,
    required this.executable,
    required this.arguments,
    this.androidIntent,
  }) : usesShell = false;

  final ExternalPlayerId playerId;
  final String executable;
  final List<String> arguments;
  final ExternalPlayerIntentPayload? androidIntent;

  /// 恒为 `false`，确保绝不通过操作系统 Shell 解释命令字符串。
  final bool usesShell;
}

/// 外部播放器启动结果。
@immutable
class ExternalPlayerLaunchResult {
  const ExternalPlayerLaunchResult._({
    required this.ok,
    required this.playerId,
    this.displayName,
    this.command,
    this.errorCode,
    this.errorMessage,
  });

  factory ExternalPlayerLaunchResult.success({
    required ExternalPlayerId playerId,
    required String displayName,
    required ExternalPlayerCommand command,
  }) => ExternalPlayerLaunchResult._(
    ok: true,
    playerId: playerId,
    displayName: displayName,
    command: command,
  );

  factory ExternalPlayerLaunchResult.failure({
    required ExternalPlayerId playerId,
    String? displayName,
    required ExternalPlayerErrorCode errorCode,
    required String errorMessage,
  }) => ExternalPlayerLaunchResult._(
    ok: false,
    playerId: playerId,
    displayName: displayName,
    errorCode: errorCode,
    errorMessage: errorMessage,
  );

  final bool ok;
  final ExternalPlayerId playerId;
  final String? displayName;
  final ExternalPlayerCommand? command;
  final ExternalPlayerErrorCode? errorCode;
  final String? errorMessage;
}

const Set<String> _allowedUriSchemes = <String>{
  'http', 'https', 'file', 'rtsp', 'rtmp', 'smb', 'dav', 'davs', 'webdav',
};

/// 跨平台外部播放器注册表。
abstract final class ExternalPlayerRegistry {
  static List<ExternalPlayerDescriptor> playersForPlatform(
    ExternalPlayerPlatform platform, {
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    switch (platform) {
      case ExternalPlayerPlatform.windows:
        final localAppData = env['LOCALAPPDATA'] ?? '';
        final userProfile = env['USERPROFILE'] ?? '';
        return <ExternalPlayerDescriptor>[
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.mpv,
            displayName: 'mpv',
            platforms: const [ExternalPlayerPlatform.windows],
            candidateExecutables: [
              'mpv.exe',
              'mpv',
              r'C:\Program Files\mpv\mpv.exe',
              r'C:\Program Files (x86)\mpv\mpv.exe',
              if (userProfile.isNotEmpty) '$userProfile\\scoop\\shims\\mpv.exe',
              if (localAppData.isNotEmpty)
                '$localAppData\\Programs\\mpv\\mpv.exe',
            ],
          ),
          const ExternalPlayerDescriptor(
            id: ExternalPlayerId.potPlayer,
            displayName: 'PotPlayer',
            platforms: [ExternalPlayerPlatform.windows],
            candidateExecutables: [
              r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini64.exe',
              r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini.exe',
              r'C:\Program Files (x86)\DAUM\PotPlayer\PotPlayerMini.exe',
              'PotPlayerMini64.exe',
              'PotPlayerMini.exe',
            ],
          ),
          const ExternalPlayerDescriptor(
            id: ExternalPlayerId.vlc,
            displayName: 'VLC',
            platforms: [ExternalPlayerPlatform.windows],
            candidateExecutables: [
              r'C:\Program Files\VideoLAN\VLC\vlc.exe',
              r'C:\Program Files (x86)\VideoLAN\VLC\vlc.exe',
              'vlc.exe',
              'vlc',
            ],
          ),
        ];
      case ExternalPlayerPlatform.macos:
        return const <ExternalPlayerDescriptor>[
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.iina,
            displayName: 'IINA',
            platforms: [ExternalPlayerPlatform.macos],
            candidateExecutables: [
              '/Applications/IINA.app/Contents/MacOS/iina-cli',
              '/Applications/IINA.app/Contents/MacOS/IINA',
              'iina',
            ],
          ),
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.mpv,
            displayName: 'mpv',
            platforms: [ExternalPlayerPlatform.macos],
            candidateExecutables: [
              '/opt/homebrew/bin/mpv',
              '/usr/local/bin/mpv',
              '/Applications/mpv.app/Contents/MacOS/mpv',
              'mpv',
            ],
          ),
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.vlc,
            displayName: 'VLC',
            platforms: [ExternalPlayerPlatform.macos],
            candidateExecutables: [
              '/Applications/VLC.app/Contents/MacOS/VLC',
              'vlc',
            ],
          ),
        ];
      case ExternalPlayerPlatform.linux:
        return const <ExternalPlayerDescriptor>[
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.mpv,
            displayName: 'mpv',
            platforms: [ExternalPlayerPlatform.linux],
            candidateExecutables: ['mpv', '/usr/bin/mpv', '/usr/local/bin/mpv'],
          ),
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.vlc,
            displayName: 'VLC',
            platforms: [ExternalPlayerPlatform.linux],
            candidateExecutables: ['vlc', '/usr/bin/vlc', '/usr/local/bin/vlc'],
          ),
        ];
      case ExternalPlayerPlatform.android:
        return const <ExternalPlayerDescriptor>[
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.mxPlayer,
            displayName: 'MX Player',
            platforms: [ExternalPlayerPlatform.android],
            isAndroidIntent: true,
            androidPackage: 'com.mxtech.videoplayer.ad',
          ),
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.vlc,
            displayName: 'VLC',
            platforms: [ExternalPlayerPlatform.android],
            isAndroidIntent: true,
            androidPackage: 'org.videolan.vlc',
          ),
          ExternalPlayerDescriptor(
            id: ExternalPlayerId.systemChooser,
            displayName: 'System Video Player',
            platforms: [ExternalPlayerPlatform.android],
            isAndroidIntent: true,
          ),
        ];
      case ExternalPlayerPlatform.ios:
      case ExternalPlayerPlatform.other:
        return const <ExternalPlayerDescriptor>[];
    }
  }
}

typedef FileExistsChecker = bool Function(String path);
typedef DetachedProcessStarter =
    Future<void> Function(String executable, List<String> arguments);
typedef AndroidIntentLauncher =
    Future<bool> Function(ExternalPlayerIntentPayload payload);

const MethodChannel _androidIntentChannel = MethodChannel(
  'fira_player/external_player',
);

bool _defaultFileExists(String path) => File(path).existsSync();

Future<void> _defaultStartProcess(String exe, List<String> args) async {
  await Process.start(
    exe,
    args,
    runInShell: false,
    mode: ProcessStartMode.detached,
  );
}

Future<bool> _defaultAndroidIntentLauncher(
  ExternalPlayerIntentPayload payload,
) async {
  try {
    return (await _androidIntentChannel.invokeMethod<bool>(
          'launchIntent',
          payload.toMap(),
        )) ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

bool _hasControlChars(String s) =>
    s.codeUnits.any((c) => c == 0 || c == 0x0A || c == 0x0D);

bool _isWindowsDrivePath(String s) =>
    s.length >= 3 &&
    ((s.codeUnitAt(0) >= 0x41 && s.codeUnitAt(0) <= 0x5A) ||
        (s.codeUnitAt(0) >= 0x61 && s.codeUnitAt(0) <= 0x7A)) &&
    s.codeUnitAt(1) == 0x3A &&
    (s.codeUnitAt(2) == 0x5C || s.codeUnitAt(2) == 0x2F);

bool _isUriWithScheme(String s) {
  if (_isWindowsDrivePath(s)) return false;
  final idx = s.indexOf(':');
  if (idx <= 1 || s.length <= idx + 1) return false;
  return RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*$').hasMatch(s.substring(0, idx));
}

/// 校验并规范化媒体目标路径/URL，防止命令、开关与危险 Scheme 注入。
String sanitizeMediaTarget(
  String rawTarget, {
  required ExternalPlayerPlatform platform,
  required ExternalPlayerId playerId,
}) {
  final target = rawTarget.trim();
  if (target.isEmpty) {
    throw const FormatException('Media target cannot be empty.');
  }
  if (_hasControlChars(target)) {
    throw const FormatException('Media target contains illegal control chars.');
  }
  if (_isUriWithScheme(target)) {
    final uri = Uri.tryParse(target);
    final scheme = uri?.scheme.toLowerCase() ?? '';
    if (uri == null || !_allowedUriSchemes.contains(scheme)) {
      throw FormatException('Unsupported or unsafe URI scheme: "$scheme".');
    }
    return target;
  }
  if (playerId == ExternalPlayerId.potPlayer &&
      platform == ExternalPlayerPlatform.windows &&
      target.startsWith('/')) {
    throw const FormatException(
      'Leading "/" switch-like target is not allowed for PotPlayer.',
    );
  }
  if (target.startsWith('-')) {
    return platform == ExternalPlayerPlatform.windows
        ? '.\\$target'
        : './$target';
  }
  return target;
}

/// 校验并规范化可选外挂字幕路径。
String? sanitizeSubtitlePath(String? rawSubtitle) {
  final trimmed = rawSubtitle?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  if (_hasControlChars(trimmed)) {
    throw const FormatException('Subtitle path contains illegal control chars.');
  }
  if (_isUriWithScheme(trimmed)) {
    final uri = Uri.tryParse(trimmed);
    final scheme = uri?.scheme.toLowerCase() ?? '';
    if (uri == null || !_allowedUriSchemes.contains(scheme)) {
      throw FormatException('Unsupported subtitle URI scheme: "$scheme".');
    }
  }
  return trimmed;
}

String? _sanitizeTitle(String? rawTitle) {
  final cleaned = rawTitle?.replaceAll(RegExp(r'[\x00\r\n]+'), ' ').trim() ?? '';
  return cleaned.isEmpty ? null : cleaned;
}

/// 为指定外部播放器安全构造参数列表（永不使用 Shell 插值）。
ExternalPlayerCommand buildExternalPlayerCommand({
  required ExternalPlayerDescriptor descriptor,
  required String executable,
  required ExternalPlayerLaunchRequest request,
  ExternalPlayerPlatform? platform,
}) {
  final targetPlatform = platform ?? ExternalPlayerPlatform.current;
  final cleanTarget = sanitizeMediaTarget(
    request.mediaTarget,
    platform: targetPlatform,
    playerId: descriptor.id,
  );
  final cleanSub = sanitizeSubtitlePath(request.subtitlePath);
  final cleanTitle = _sanitizeTitle(request.title);

  if (descriptor.isAndroidIntent ||
      targetPlatform == ExternalPlayerPlatform.android) {
    return ExternalPlayerCommand(
      playerId: descriptor.id,
      executable: descriptor.androidPackage ?? 'android.intent.action.VIEW',
      arguments: const [],
      androidIntent: ExternalPlayerIntentPayload(
        action: 'android.intent.action.VIEW',
        uri: cleanTarget,
        mimeType: 'video/*',
        packageName: descriptor.androidPackage,
        subtitleUri: cleanSub,
        title: cleanTitle,
      ),
    );
  }

  final cleanExe = executable.trim();
  if (cleanExe.isEmpty || _hasControlChars(cleanExe)) {
    throw const FormatException('Invalid external player executable path.');
  }

  final args = switch (descriptor.id) {
    ExternalPlayerId.mpv => <String>[
      '--force-window=yes',
      if (cleanTitle != null) '--force-media-title=$cleanTitle',
      if (cleanSub != null) '--sub-file=$cleanSub',
      '--',
      cleanTarget,
    ],
    ExternalPlayerId.potPlayer => <String>[
      cleanTarget,
      if (cleanSub != null) '/sub=$cleanSub',
    ],
    ExternalPlayerId.vlc => <String>[
      if (cleanSub != null) '--sub-file=$cleanSub',
      if (cleanTitle != null) '--meta-title=$cleanTitle',
      '--',
      cleanTarget,
    ],
    ExternalPlayerId.iina => <String>[
      if (cleanSub != null) '--mpv-sub-file=$cleanSub',
      if (cleanTitle != null) '--mpv-force-media-title=$cleanTitle',
      '--',
      cleanTarget,
    ],
    ExternalPlayerId.custom ||
    ExternalPlayerId.mxPlayer ||
    ExternalPlayerId.systemChooser => <String>[cleanTarget],
  };

  return ExternalPlayerCommand(
    playerId: descriptor.id,
    executable: cleanExe,
    arguments: List<String>.unmodifiable(args),
  );
}

/// 在绝对路径与 `PATH` 环境变量中解析候选可执行文件（纯 Dart 扫描，不调用 Shell）。
String? resolveExecutableCandidate(
  List<String> candidates, {
  ExternalPlayerPlatform? platform,
  Map<String, String>? environment,
  FileExistsChecker? fileExists,
}) {
  final targetPlatform = platform ?? ExternalPlayerPlatform.current;
  final env = environment ?? Platform.environment;
  final exists = fileExists ?? _defaultFileExists;
  final pathSep = targetPlatform == ExternalPlayerPlatform.windows ? ';' : ':';
  final dirSep = targetPlatform == ExternalPlayerPlatform.windows ? '\\' : '/';
  final pathDirs = (env['PATH'] ?? env['Path'] ?? '')
      .split(pathSep)
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList(growable: false);

  for (final raw in candidates) {
    final candidate = raw.trim();
    if (candidate.isEmpty || _hasControlChars(candidate)) continue;
    if (candidate.contains('/') || candidate.contains('\\')) {
      if (exists(candidate)) return candidate;
      continue;
    }
    for (final dir in pathDirs) {
      final base = dir.endsWith('/') || dir.endsWith('\\')
          ? dir.substring(0, dir.length - 1)
          : dir;
      final fullPath = '$base$dirSep$candidate';
      if (exists(fullPath)) return fullPath;
    }
  }
  return null;
}

/// 检测当前平台上可用的外部播放器列表（含可选自定义路径）。
List<DetectedExternalPlayer> detectInstalledPlayers({
  ExternalPlayerPlatform? platform,
  String? customExecutablePath,
  Map<String, String>? environment,
  FileExistsChecker? fileExists,
  bool includeUnavailable = false,
}) {
  final targetPlatform = platform ?? ExternalPlayerPlatform.current;
  final descriptors = ExternalPlayerRegistry.playersForPlatform(
    targetPlatform,
    environment: environment,
  );
  final results = <DetectedExternalPlayer>[];

  for (final desc in descriptors) {
    if (desc.isAndroidIntent) {
      results.add(
        DetectedExternalPlayer(
          descriptor: desc,
          resolvedExecutable: desc.androidPackage ?? 'android.intent.action.VIEW',
          isAvailable: targetPlatform == ExternalPlayerPlatform.android,
        ),
      );
      continue;
    }
    final resolved = resolveExecutableCandidate(
      desc.candidateExecutables,
      platform: targetPlatform,
      environment: environment,
      fileExists: fileExists,
    );
    if (resolved != null || includeUnavailable) {
      results.add(
        DetectedExternalPlayer(
          descriptor: desc,
          resolvedExecutable: resolved ??
              (desc.candidateExecutables.isNotEmpty
                  ? desc.candidateExecutables.first
                  : ''),
          isAvailable: resolved != null,
        ),
      );
    }
  }

  final customPath = customExecutablePath?.trim() ?? '';
  if (customPath.isNotEmpty) {
    final customDesc = ExternalPlayerDescriptor.custom(customPath);
    final resolved = resolveExecutableCandidate(
      [customPath],
      platform: targetPlatform,
      environment: environment,
      fileExists: fileExists,
    );
    if (resolved != null || includeUnavailable) {
      results.add(
        DetectedExternalPlayer(
          descriptor: customDesc,
          resolvedExecutable: resolved ?? customPath,
          isAvailable: resolved != null,
        ),
      );
    }
  }
  return results;
}

/// 安全启动外部播放器并返回结构化结果。
Future<ExternalPlayerLaunchResult> launchExternalPlayer({
  required ExternalPlayerDescriptor descriptor,
  required ExternalPlayerLaunchRequest request,
  String? resolvedExecutable,
  ExternalPlayerPlatform? platform,
  Map<String, String>? environment,
  FileExistsChecker? fileExists,
  DetachedProcessStarter? processStarter,
  AndroidIntentLauncher? androidIntentLauncher,
}) async {
  final targetPlatform = platform ?? ExternalPlayerPlatform.current;
  if (!descriptor.platforms.contains(targetPlatform)) {
    return ExternalPlayerLaunchResult.failure(
      playerId: descriptor.id,
      displayName: descriptor.displayName,
      errorCode: ExternalPlayerErrorCode.unsupportedPlatform,
      errorMessage:
          '${descriptor.displayName} is not supported on ${targetPlatform.name}.',
    );
  }

  try {
    sanitizeMediaTarget(
      request.mediaTarget,
      platform: targetPlatform,
      playerId: descriptor.id,
    );
  } on FormatException catch (e) {
    return ExternalPlayerLaunchResult.failure(
      playerId: descriptor.id,
      displayName: descriptor.displayName,
      errorCode: ExternalPlayerErrorCode.invalidTarget,
      errorMessage: e.message,
    );
  }

  try {
    sanitizeSubtitlePath(request.subtitlePath);
  } on FormatException catch (e) {
    return ExternalPlayerLaunchResult.failure(
      playerId: descriptor.id,
      displayName: descriptor.displayName,
      errorCode: ExternalPlayerErrorCode.invalidSubtitle,
      errorMessage: e.message,
    );
  }

  if (descriptor.isAndroidIntent) {
    final cmd = buildExternalPlayerCommand(
      descriptor: descriptor,
      executable: descriptor.androidPackage ?? 'android.intent.action.VIEW',
      request: request,
      platform: targetPlatform,
    );
    final launched = await (androidIntentLauncher ?? _defaultAndroidIntentLauncher)(
      cmd.androidIntent!,
    );
    if (!launched) {
      return ExternalPlayerLaunchResult.failure(
        playerId: descriptor.id,
        displayName: descriptor.displayName,
        errorCode: ExternalPlayerErrorCode.launchFailed,
        errorMessage: 'Unable to open Android intent for ${descriptor.displayName}.',
      );
    }
    return ExternalPlayerLaunchResult.success(
      playerId: descriptor.id,
      displayName: descriptor.displayName,
      command: cmd,
    );
  }

  final exeCandidate = resolvedExecutable?.trim();
  if (exeCandidate != null && _hasControlChars(exeCandidate)) {
    return ExternalPlayerLaunchResult.failure(
      playerId: descriptor.id,
      displayName: descriptor.displayName,
      errorCode: ExternalPlayerErrorCode.invalidExecutable,
      errorMessage: 'Executable path contains illegal control characters.',
    );
  }

  final executable = resolveExecutableCandidate(
    (exeCandidate != null && exeCandidate.isNotEmpty)
        ? [exeCandidate]
        : descriptor.candidateExecutables,
    platform: targetPlatform,
    environment: environment,
    fileExists: fileExists,
  );
  if (executable == null) {
    return ExternalPlayerLaunchResult.failure(
      playerId: descriptor.id,
      displayName: descriptor.displayName,
      errorCode: ExternalPlayerErrorCode.playerNotFound,
      errorMessage: '${descriptor.displayName} executable was not found.',
    );
  }

  final cmd = buildExternalPlayerCommand(
    descriptor: descriptor,
    executable: executable,
    request: request,
    platform: targetPlatform,
  );
  try {
    await (processStarter ?? _defaultStartProcess)(cmd.executable, cmd.arguments);
    return ExternalPlayerLaunchResult.success(
      playerId: descriptor.id,
      displayName: descriptor.displayName,
      command: cmd,
    );
  } catch (e) {
    return ExternalPlayerLaunchResult.failure(
      playerId: descriptor.id,
      displayName: descriptor.displayName,
      errorCode: ExternalPlayerErrorCode.launchFailed,
      errorMessage: 'Failed to start ${descriptor.displayName}: $e',
    );
  }
}
