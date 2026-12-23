// 桌面端在线自更新引擎（Windows / Linux AppImage & 便携包 / macOS .app）。
// 模式：流式下载 → 纯 Dart SHA-256 校验 → 解压/暂存 → 独立后台脚本等待退出、安全替换并自动拉起新版。
// 所有脚本路径均使用单引号严格转义，零 shell 注入风险；只读安装目录自动降级为 GitHub 手动下载。

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable, kIsWeb;

import 'app_updater.dart';

enum DesktopUpdateStep { downloading, verifying, extracting }

enum DesktopInstallMode {
  windowsPortable,
  macosAppBundle,
  linuxAppImage,
  linuxPortable,
}

enum SelfUpdateUnsupportedReason {
  unsupportedPlatform,
  missingExecutable,
  macosNotAppBundle,
  macosReadOnlyVolume,
  installDirNotWritable,
}

@immutable
class DesktopUpdateProgress {
  const DesktopUpdateProgress({
    required this.step,
    required this.receivedBytes,
    required this.totalBytes,
    this.bytesPerSecond = 0,
  });

  final DesktopUpdateStep step;
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

class UpdateCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

@immutable
class SelfUpdateCapability {
  const SelfUpdateCapability({
    required this.supported,
    this.mode,
    this.targetPath,
    this.executablePath,
    this.unsupportedReason,
  });

  final bool supported;
  final DesktopInstallMode? mode;
  final String? targetPath;
  final String? executablePath;
  final SelfUpdateUnsupportedReason? unsupportedReason;
}

@immutable
class StagedDesktopUpdate {
  const StagedDesktopUpdate({
    required this.version,
    required this.mode,
    required this.stagingDir,
    required this.payloadPath,
    required this.targetPath,
    required this.executablePath,
    required this.operatingSystem,
    required this.verified,
  });

  final String version;
  final DesktopInstallMode mode;
  final String stagingDir;
  final String payloadPath;
  final String targetPath;
  final String executablePath;
  final String operatingSystem;
  final bool verified;
}

/// 从 macOS 可执行文件路径解析所属 `.app` 包路径。
String? resolveMacOsAppBundle(String executablePath) {
  var current = File(executablePath).parent;
  for (var i = 0; i < 6; i++) {
    if (_basename(current.path).toLowerCase().endsWith('.app')) return current.path;
    final parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }
  return null;
}

/// 为当前桌面安装模式从 [AppUpdateInfo] 中挑选对应的自更新发布资产。
UpdateAssetDescriptor? selectDesktopUpdateAsset(
  AppUpdateInfo info,
  DesktopInstallMode mode,
) {
  UpdateAssetDescriptor? pick(String? url, String? name, int? size, String fb) {
    if (url == null || url.isEmpty) return null;
    final seg = Uri.tryParse(url)?.pathSegments.lastOrNull;
    return (
      url: url,
      name: name ?? ((seg != null && seg.isNotEmpty) ? seg : fb),
      sizeBytes: size,
    );
  }

  return switch (mode) {
    DesktopInstallMode.windowsPortable => pick(
      info.windowsZipUrl, info.windowsZipName, info.windowsZipSizeBytes,
      'fira-player-${info.version}-windows-x64.zip',
    ),
    DesktopInstallMode.macosAppBundle => pick(
      info.macosArchiveUrl, info.macosArchiveName, info.macosArchiveSizeBytes,
      'fira-player-${info.version}-macos-arm64.tar.gz',
    ),
    DesktopInstallMode.linuxAppImage => pick(
      info.linuxAppImageUrl, info.linuxAppImageName, info.linuxAppImageSizeBytes,
      'fira-player-${info.version}-linux-x64.AppImage',
    ),
    DesktopInstallMode.linuxPortable => pick(
      info.linuxArchiveUrl, info.linuxArchiveName, info.linuxArchiveSizeBytes,
      'fira-player-${info.version}-linux-x64.tar.gz',
    ),
  };
}

/// 探测当前桌面环境是否支持应用内就地自更新。
SelfUpdateCapability checkDesktopSelfUpdateCapability({
  String? resolvedExecutableOverride,
  String? operatingSystemOverride,
  Map<String, String>? environmentOverride,
  bool Function(Directory dir)? writableProbeOverride,
}) {
  if (kIsWeb && operatingSystemOverride == null) {
    return const SelfUpdateCapability(
      supported: false,
      unsupportedReason: SelfUpdateUnsupportedReason.unsupportedPlatform,
    );
  }
  final os = operatingSystemOverride ?? Platform.operatingSystem;
  if (os != 'windows' && os != 'macos' && os != 'linux') {
    return const SelfUpdateCapability(
      supported: false,
      unsupportedReason: SelfUpdateUnsupportedReason.unsupportedPlatform,
    );
  }
  final probe = writableProbeOverride ?? _probeWritable;
  final env = environmentOverride ?? Platform.environment;

  if (os == 'linux') {
    final appImage = env['APPIMAGE']?.trim();
    if (appImage != null && appImage.isNotEmpty) {
      return probe(File(appImage).parent)
          ? SelfUpdateCapability(
              supported: true,
              mode: DesktopInstallMode.linuxAppImage,
              targetPath: appImage,
              executablePath: appImage,
            )
          : const SelfUpdateCapability(
              supported: false,
              mode: DesktopInstallMode.linuxAppImage,
              unsupportedReason: SelfUpdateUnsupportedReason.installDirNotWritable,
            );
    }
  }

  final exe = resolvedExecutableOverride ?? Platform.resolvedExecutable;
  if (exe.isEmpty) {
    return const SelfUpdateCapability(
      supported: false,
      unsupportedReason: SelfUpdateUnsupportedReason.missingExecutable,
    );
  }

  if (os == 'macos') {
    final bundle = resolveMacOsAppBundle(exe);
    if (bundle == null) {
      return const SelfUpdateCapability(
        supported: false,
        unsupportedReason: SelfUpdateUnsupportedReason.macosNotAppBundle,
      );
    }
    if (bundle.startsWith('/Volumes/') || bundle.contains('/AppTranslocation/')) {
      return const SelfUpdateCapability(
        supported: false,
        mode: DesktopInstallMode.macosAppBundle,
        unsupportedReason: SelfUpdateUnsupportedReason.macosReadOnlyVolume,
      );
    }
    return probe(Directory(bundle).parent)
        ? SelfUpdateCapability(
            supported: true,
            mode: DesktopInstallMode.macosAppBundle,
            targetPath: bundle,
            executablePath: bundle,
          )
        : const SelfUpdateCapability(
            supported: false,
            mode: DesktopInstallMode.macosAppBundle,
            unsupportedReason: SelfUpdateUnsupportedReason.installDirNotWritable,
          );
  }

  final mode = os == 'windows'
      ? DesktopInstallMode.windowsPortable
      : DesktopInstallMode.linuxPortable;
  final installDir = File(exe).parent;
  return probe(installDir)
      ? SelfUpdateCapability(
          supported: true,
          mode: mode,
          targetPath: installDir.path,
          executablePath: exe,
        )
      : SelfUpdateCapability(
          supported: false,
          mode: mode,
          unsupportedReason: SelfUpdateUnsupportedReason.installDirNotWritable,
        );
}

bool _probeWritable(Directory dir) {
  if (!dir.existsSync()) return false;
  final probe = File(
    '${dir.path}${Platform.pathSeparator}.fira-update-probe-$pid',
  );
  try {
    probe.writeAsStringSync('ok');
    probe.deleteSync();
    return true;
  } catch (_) {
    try {
      if (probe.existsSync()) probe.deleteSync();
    } catch (_) {}
    return false;
  }
}

/// 从解压目录定位真正的安装载荷根目录（macOS 定位 `.app`，Win/Linux 自动解包单一外层文件夹）。
Directory resolveDesktopPayloadRoot(Directory extracted, {required String os}) {
  final entries = extracted.listSync(followLinks: false);
  final dirs = entries.whereType<Directory>().where((d) {
    final base = _basename(d.path);
    return base != '__MACOSX' && !base.startsWith('.');
  }).toList();
  final files = entries
      .whereType<File>()
      .where((f) => !_basename(f.path).startsWith('.'))
      .toList();

  if (os == 'macos') {
    for (final d in dirs) {
      if (_basename(d.path).toLowerCase().endsWith('.app')) return d;
    }
    for (final d in dirs) {
      for (final sub in d.listSync(followLinks: false).whereType<Directory>()) {
        if (_basename(sub.path).toLowerCase().endsWith('.app')) return sub;
      }
    }
    throw StateError('No .app bundle found in macOS update archive');
  }
  return (files.isEmpty && dirs.length == 1) ? dirs.first : extracted;
}

/// 下载桌面更新资产、执行 SHA-256 校验，并在临时目录完成暂存（解压或 chmod +x）。
Future<StagedDesktopUpdate> downloadAndStageDesktopUpdate(
  AppUpdateInfo info, {
  required SelfUpdateCapability capability,
  void Function(DesktopUpdateProgress progress)? onProgress,
  UpdateCancelToken? cancelToken,
  Directory? stagingRootOverride,
  String? operatingSystemOverride,
  HttpClient? httpClient,
  Future<String?> Function(String url)? textFetcher,
  Future<void> Function(File archive, Directory extractedDir, String os)?
  archiveExtractorOverride,
}) async {
  final mode = capability.mode;
  if (!capability.supported ||
      mode == null ||
      capability.targetPath == null ||
      capability.executablePath == null) {
    throw StateError('Desktop in-app self-update is not supported here');
  }

  final asset = selectDesktopUpdateAsset(info, mode);
  if (asset == null) {
    throw StateError('No compatible release asset available for $mode');
  }

  final os = operatingSystemOverride ?? Platform.operatingSystem;
  final root = stagingRootOverride ?? Directory.systemTemp;
  final safeVersion = info.version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
  final safeAssetName = asset.name.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
  final stagingDir = Directory(
    '${root.path}${Platform.pathSeparator}fira-update-$safeVersion-$pid',
  );
  if (stagingDir.existsSync()) await stagingDir.delete(recursive: true);
  await stagingDir.create(recursive: true);

  final archiveFile = File('${stagingDir.path}${Platform.pathSeparator}$safeAssetName');

  StagedDesktopUpdate buildStaged(String payloadPath, bool verified) =>
      StagedDesktopUpdate(
        version: info.version,
        mode: mode,
        stagingDir: stagingDir.path,
        payloadPath: payloadPath,
        targetPath: capability.targetPath!,
        executablePath: capability.executablePath!,
        operatingSystem: os,
        verified: verified,
      );

  try {
    if (cancelToken?.isCancelled == true) throw const UpdateCancelledException();

    String? expectedSha;
    if (info.sha256SumsUrl != null && info.sha256SumsUrl!.isNotEmpty) {
      final fetcher = textFetcher ?? (u) => fetchTextAsset(u, httpClient: httpClient);
      final sums = await fetcher(info.sha256SumsUrl!);
      if (sums != null) expectedSha = lookupSha256ForAsset(sums, asset.name);
    }
    if (cancelToken?.isCancelled == true) throw const UpdateCancelledException();

    final stopwatch = Stopwatch()..start();
    var lastEmitMs = -1000;
    final expectedSize = asset.sizeBytes ?? 0;
    void emit(DesktopUpdateStep step, int rec, int tot, [double bps = 0]) =>
        onProgress?.call(DesktopUpdateProgress(
          step: step, receivedBytes: rec, totalBytes: tot, bytesPerSecond: bps,
        ));
    emit(DesktopUpdateStep.downloading, 0, expectedSize);

    final downloaded = await downloadAndVerifyUpdateAsset(
      url: asset.url,
      destPath: archiveFile.path,
      expectedSha256: expectedSha,
      httpClient: httpClient,
      isCancelled: () => cancelToken?.isCancelled == true,
      onProgress: (received, total) {
        final effTotal = total ?? expectedSize;
        final elapsedMs = stopwatch.elapsedMilliseconds;
        if (elapsedMs - lastEmitMs >= 120 || (effTotal > 0 && received >= effTotal)) {
          lastEmitMs = elapsedMs;
          final speed = elapsedMs > 0 ? received * 1000.0 / elapsedMs : 0.0;
          emit(DesktopUpdateStep.downloading, received, effTotal, speed);
        }
      },
    );
    if (cancelToken?.isCancelled == true) throw const UpdateCancelledException();

    emit(DesktopUpdateStep.verifying, downloaded.bytesWritten, downloaded.bytesWritten);
    if (mode == DesktopInstallMode.linuxAppImage) {
      if (os == 'linux') await Process.run('chmod', ['+x', archiveFile.path]);
      return buildStaged(archiveFile.path, downloaded.verified);
    }

    emit(DesktopUpdateStep.extracting, downloaded.bytesWritten, downloaded.bytesWritten);
    final extractedDir = Directory('${stagingDir.path}${Platform.pathSeparator}extracted')
      ..createSync(recursive: true);

    if (archiveExtractorOverride != null) {
      await archiveExtractorOverride(archiveFile, extractedDir, os);
    } else {
      await _extractArchive(archiveFile, extractedDir, os: os);
    }
    if (cancelToken?.isCancelled == true) throw const UpdateCancelledException();

    if (os == 'macos' && archiveExtractorOverride == null) {
      await Process.run('xattr', ['-dr', 'com.apple.quarantine', extractedDir.path]);
    }
    final payloadDir = resolveDesktopPayloadRoot(extractedDir, os: os);
    return buildStaged(payloadDir.path, downloaded.verified);
  } catch (_) {
    try {
      if (stagingDir.existsSync()) await stagingDir.delete(recursive: true);
    } catch (_) {}
    rethrow;
  }
}

Future<void> _extractArchive(
  File archive,
  Directory targetDir, {
  required String os,
}) async {
  final lower = archive.path.toLowerCase();
  ProcessResult res;
  if (os == 'windows') {
    res = await Process.run('tar', ['-xf', archive.path, '-C', targetDir.path]);
    if (res.exitCode != 0) {
      res = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "Expand-Archive -LiteralPath '${_psEscape(archive.path)}' -DestinationPath '${_psEscape(targetDir.path)}' -Force",
      ]);
    }
  } else if (os == 'macos' && lower.endsWith('.zip')) {
    res = await Process.run('ditto', ['-x', '-k', archive.path, targetDir.path]);
  } else if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
    res = await Process.run('tar', ['-xzf', archive.path, '-C', targetDir.path]);
  } else if (lower.endsWith('.zip')) {
    res = await Process.run('unzip', ['-q', archive.path, '-d', targetDir.path]);
  } else {
    throw UnsupportedError('Unsupported update archive format: ${archive.path}');
  }
  if (res.exitCode != 0) {
    throw StateError('Failed to extract update archive: ${res.stderr}');
  }
}

/// Windows 独立后台拉起命令：经 `cmd.exe /c start` 脱离当前进程作业/控制台，防止退出主程序时终止更新脚本。
List<String> windowsApplyHelperCommand(String scriptPath) => [
  '/c', 'start', '', '/min',
  'powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass',
  '-WindowStyle', 'Hidden', '-File', scriptPath,
];

void _appendWindowsUpdateLog(String message) {
  try {
    final base = Platform.environment['LOCALAPPDATA'];
    if (base == null || base.isEmpty) return;
    final dir = Directory('$base\\FiraPlayer')..createSync(recursive: true);
    File('${dir.path}\\update.log').writeAsStringSync(
      '${DateTime.now().toIso8601String()} $message\n',
      mode: FileMode.append,
    );
  } catch (_) {}
}

/// 生成独立 OS 替换脚本并在后台启动，随后退出当前进程以完成替换与重启。
Future<void> applyStagedDesktopUpdateAndRelaunch(
  StagedDesktopUpdate staged, {
  bool exitProcess = true,
  int? waitForPidOverride,
  Future<void> Function()? onBeforeExit,
}) async {
  final waitPid = waitForPidOverride ?? pid;
  if (staged.mode == DesktopInstallMode.windowsPortable) {
    final script = File('${staged.stagingDir}\\apply.ps1');
    await script.writeAsString(buildWindowsApplyScript(
      waitPid: waitPid, payloadDir: staged.payloadPath,
      targetDir: staged.targetPath, executablePath: staged.executablePath,
      stagingDir: staged.stagingDir,
    ));
    _appendWindowsUpdateLog('launching helper for ${staged.version} (pid $waitPid)');
    await Process.start('cmd.exe', windowsApplyHelperCommand(script.path), mode: ProcessStartMode.detached);
    _appendWindowsUpdateLog('helper spawned');
  } else {
    final script = File('${staged.stagingDir}/apply.sh');
    final content = switch (staged.mode) {
      DesktopInstallMode.macosAppBundle => buildMacOsApplyScript(
        waitPid: waitPid, payloadApp: staged.payloadPath,
        targetApp: staged.targetPath, stagingDir: staged.stagingDir,
      ),
      DesktopInstallMode.linuxAppImage => buildLinuxAppImageApplyScript(
        waitPid: waitPid, payloadAppImage: staged.payloadPath,
        targetAppImage: staged.targetPath, stagingDir: staged.stagingDir,
      ),
      DesktopInstallMode.linuxPortable => buildLinuxPortableApplyScript(
        waitPid: waitPid, payloadDir: staged.payloadPath, targetDir: staged.targetPath,
        executablePath: staged.executablePath, stagingDir: staged.stagingDir,
      ),
      DesktopInstallMode.windowsPortable => '',
    };
    await script.writeAsString(content);
    await Process.start('/bin/sh', [script.path], mode: ProcessStartMode.detached);
  }

  if (onBeforeExit != null) await onBeforeExit();
  if (exitProcess) exit(0);
}

/// 生成 Windows PowerShell 原子两阶段替换脚本（保留用户目录数据，锁文件重试与失败自动回滚）。
String buildWindowsApplyScript({
  required int waitPid,
  required String payloadDir,
  required String targetDir,
  required String executablePath,
  required String stagingDir,
  int maxCopyAttempts = 60,
  int retryDelayMs = 500,
  bool relaunch = true,
  String? logFilePathOverride,
}) {
  final pPayload = _psEscape(payloadDir);
  final pTarget = _psEscape(targetDir);
  final pExe = _psEscape(executablePath);
  final pStage = _psEscape(stagingDir);
  final logInit = logFilePathOverride != null
      ? "\$log = '${_psEscape(logFilePathOverride)}'\n\$logDir = Split-Path -Parent \$log\nif (\$logDir) { New-Item -ItemType Directory -Force -Path \$logDir | Out-Null }"
      : r"$logDir = Join-Path $env:LOCALAPPDATA 'FiraPlayer'" '\n'
        r'New-Item -ItemType Directory -Force -Path $logDir | Out-Null' '\n'
        r"$log = Join-Path $logDir 'update.log'";
  final relaunchBlock = relaunch
      ? r"try { Start-Process -FilePath $exe -WorkingDirectory $target; Log 'relaunched Fira Player' } catch { Log ('relaunch failed: ' + $_.Exception.Message) }"
      : '';
  return '''
\$ErrorActionPreference = 'Stop'
$logInit
function Log(\$m) { try { Add-Content -LiteralPath \$log -Value ("{0:o} {1}" -f (Get-Date), \$m) } catch {} }
\$payload = '$pPayload'
\$target = '$pTarget'
\$exe = '$pExe'
\$stage = '$pStage'
\$backupDir = Join-Path \$target '.fira-update-backup'
Log 'waiting for Fira Player to exit'
\$waitPid = $waitPid
for (\$i = 0; \$i -lt 240; \$i++) {
  if (-not (Get-Process -Id \$waitPid -ErrorAction SilentlyContinue)) { break }
  Start-Sleep -Milliseconds 250
}
\$exeFull = [System.IO.Path]::GetFullPath(\$exe)
\$exeName = [System.IO.Path]::GetFileNameWithoutExtension(\$exeFull)
\$siblings = @(Get-Process -Name \$exeName -ErrorAction SilentlyContinue | Where-Object {
  try { \$_.Id -ne \$waitPid -and \$_.Path -and [string]::Equals([System.IO.Path]::GetFullPath(\$_.Path), \$exeFull, [StringComparison]::OrdinalIgnoreCase) } catch { \$false }
})
if (\$siblings.Count -gt 0) {
  foreach (\$proc in \$siblings) { try { Stop-Process -Id \$proc.Id -Force -ErrorAction SilentlyContinue } catch {} }
  for (\$i = 0; \$i -lt 40; \$i++) {
    if (@(\$siblings | Where-Object { Get-Process -Id \$_.Id -ErrorAction SilentlyContinue }).Count -eq 0) { break }
    Start-Sleep -Milliseconds 250
  }
}
Start-Sleep -Milliseconds 300
\$payloadFull = (Get-Item -LiteralPath \$payload).FullName.TrimEnd('\\')
\$payloadFiles = @(Get-ChildItem -LiteralPath \$payloadFull -Recurse -File)
\$copied = \$false
for (\$attempt = 1; \$attempt -le $maxCopyAttempts; \$attempt++) {
  \$movedFiles = New-Object System.Collections.Generic.List[string]
  \$copiedFiles = New-Object System.Collections.Generic.List[string]
  \$failedPath = ''
  \$attemptBackup = Join-Path \$backupDir ("\$waitPid-\$attempt")
  try {
    if (Test-Path -LiteralPath \$backupDir) { Remove-Item -LiteralPath \$backupDir -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Force -Path \$attemptBackup | Out-Null
    foreach (\$item in \$payloadFiles) {
      \$rel = \$item.FullName.Substring(\$payloadFull.Length + 1)
      \$dest = Join-Path \$target \$rel
      if (Test-Path -LiteralPath \$dest) {
        \$failedPath = \$rel
        \$bak = Join-Path \$attemptBackup \$rel
        \$bp = Split-Path -Parent \$bak
        if (-not (Test-Path -LiteralPath \$bp)) { New-Item -ItemType Directory -Force -Path \$bp | Out-Null }
        Move-Item -LiteralPath \$dest -Destination \$bak -Force -ErrorAction Stop
        \$movedFiles.Add(\$rel) | Out-Null
      }
    }
    foreach (\$item in \$payloadFiles) {
      \$rel = \$item.FullName.Substring(\$payloadFull.Length + 1)
      \$failedPath = \$rel
      \$dest = Join-Path \$target \$rel
      \$dp = Split-Path -Parent \$dest
      if (-not (Test-Path -LiteralPath \$dp)) { New-Item -ItemType Directory -Force -Path \$dp | Out-Null }
      Copy-Item -LiteralPath \$item.FullName -Destination \$dest -Force -ErrorAction Stop
      \$copiedFiles.Add(\$dest) | Out-Null
    }
    \$copied = \$true
    break
  } catch {
    \$errMsg = \$_.Exception.Message
    foreach (\$c in \$copiedFiles) { Remove-Item -LiteralPath \$c -Force -ErrorAction SilentlyContinue }
    for (\$j = \$movedFiles.Count - 1; \$j -ge 0; \$j--) {
      \$rel = \$movedFiles[\$j]
      \$bak = Join-Path \$attemptBackup \$rel
      \$dest = Join-Path \$target \$rel
      if (Test-Path -LiteralPath \$bak) { try { Move-Item -LiteralPath \$bak -Destination \$dest -Force -ErrorAction Stop } catch {} }
    }
    if (\$attempt -eq 1 -or (\$attempt % 10) -eq 0 -or \$attempt -eq $maxCopyAttempts) { Log ("copy attempt \$attempt failed (\$failedPath): " + \$errMsg) }
    Start-Sleep -Milliseconds $retryDelayMs
  }
}
if (\$copied) { Log 'files replaced' } else { Log 'copy failed after retries' }
Remove-Item -LiteralPath \$backupDir -Recurse -Force -ErrorAction SilentlyContinue
$relaunchBlock
Start-Sleep -Milliseconds 500
if (\$copied) { Remove-Item -LiteralPath \$stage -Recurse -Force -ErrorAction SilentlyContinue }
''';
}

String _posixWaitHeader(int waitPid) => '''
#!/bin/sh
set -e
PID=$waitPid
i=0
while kill -0 "\$PID" 2>/dev/null && [ "\$i" -lt 80 ]; do
  sleep 0.25
  i=\$((i + 1))
done''';

/// 生成 macOS `.app` 包原子替换与 `open -n` 重启脚本。
String buildMacOsApplyScript({
  required int waitPid,
  required String payloadApp,
  required String targetApp,
  required String stagingDir,
  bool relaunch = true,
}) {
  final sPayload = _shEscape(payloadApp);
  final sTarget = _shEscape(targetApp);
  final sBackup = _shEscape('$targetApp.fira-old');
  final sStage = _shEscape(stagingDir);
  final relaunchLine = relaunch ? "open -n '$sTarget'\n" : '';
  return '''
${_posixWaitHeader(waitPid)}
rm -rf '$sBackup'
mv '$sTarget' '$sBackup'
if mv '$sPayload' '$sTarget'; then
  rm -rf '$sBackup'
else
  mv '$sBackup' '$sTarget'
  exit 1
fi
xattr -dr com.apple.quarantine '$sTarget' 2>/dev/null || true
${relaunchLine}rm -rf '$sStage'
''';
}

/// 生成 Linux AppImage 同文件系统原子替换并重启脚本。
String buildLinuxAppImageApplyScript({
  required int waitPid,
  required String payloadAppImage,
  required String targetAppImage,
  required String stagingDir,
  bool relaunch = true,
}) {
  final sPayload = _shEscape(payloadAppImage);
  final sTarget = _shEscape(targetAppImage);
  final sTempNew = _shEscape('$targetAppImage.fira-new');
  final sBackup = _shEscape('$targetAppImage.fira-old');
  final sStage = _shEscape(stagingDir);
  final relaunchLine = relaunch ? "nohup '$sTarget' >/dev/null 2>&1 &\n" : '';
  return '''
${_posixWaitHeader(waitPid)}
rm -f '$sTempNew' '$sBackup'
cp -f '$sPayload' '$sTempNew'
chmod +x '$sTempNew'
if [ -e '$sTarget' ]; then mv -f '$sTarget' '$sBackup'; fi
if mv -f '$sTempNew' '$sTarget'; then
  rm -f '$sBackup'
else
  if [ -e '$sBackup' ]; then mv -f '$sBackup' '$sTarget'; fi
  rm -f '$sTempNew'
  exit 1
fi
${relaunchLine}rm -rf '$sStage'
''';
}

/// 生成 Linux 便携目录替换与重启脚本。
String buildLinuxPortableApplyScript({
  required int waitPid,
  required String payloadDir,
  required String targetDir,
  required String executablePath,
  required String stagingDir,
  bool relaunch = true,
}) {
  final sPayload = _shEscape(payloadDir);
  final sTarget = _shEscape(targetDir);
  final sExe = _shEscape(executablePath);
  final sStage = _shEscape(stagingDir);
  final relaunchLine = relaunch ? "nohup '$sExe' >/dev/null 2>&1 &\n" : '';
  return '''
${_posixWaitHeader(waitPid)}
cp -a '$sPayload'/. '$sTarget'/
chmod +x '$sExe' 2>/dev/null || true
${relaunchLine}rm -rf '$sStage'
''';
}

String _psEscape(String s) => s.replaceAll("'", "''");
String _shEscape(String s) => s.replaceAll("'", r"'\''");
String _basename(String path) =>
    path.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).lastOrNull ?? '';
