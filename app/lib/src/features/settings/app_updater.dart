// GitHub Releases 应用内更新与 Android APK 校验安装引擎（纯 dart:io，零外部原生依赖）。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';

/// 当前应用版本号（与 `app/pubspec.yaml` 保持一致）。
const String kFiraAppVersion = '0.2.0-beta.1';

const String kFiraReleasesApiUrl =
    'https://api.github.com/repos/aoxzh/fira-player/releases?per_page=10';
const String kFiraReleasesPageUrl =
    'https://github.com/aoxzh/fira-player/releases';

/// 单个可下载资产描述（URL、文件名、字节数）。
typedef UpdateAssetDescriptor = ({String url, String name, int? sizeBytes});

/// 单条 GitHub Release 解析后的全平台资产与元数据。
@immutable
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.releaseUrl,
    required this.notes,
    required this.isPrerelease,
    this.apkDownloadUrl,
    this.apkAssetName,
    this.apkSizeBytes,
    this.windowsZipUrl,
    this.windowsZipName,
    this.windowsZipSizeBytes,
    this.windowsInstallerUrl,
    this.macosArchiveUrl,
    this.macosArchiveName,
    this.macosArchiveSizeBytes,
    this.macosDmgUrl,
    this.linuxArchiveUrl,
    this.linuxArchiveName,
    this.linuxArchiveSizeBytes,
    this.linuxAppImageUrl,
    this.linuxAppImageName,
    this.linuxAppImageSizeBytes,
    this.sha256SumsUrl,
  });

  final String version;
  final String releaseUrl;
  final String notes;
  final bool isPrerelease;
  final String? apkDownloadUrl;
  final String? apkAssetName;
  final int? apkSizeBytes;
  final String? windowsZipUrl;
  final String? windowsZipName;
  final int? windowsZipSizeBytes;
  final String? windowsInstallerUrl;
  final String? macosArchiveUrl;
  final String? macosArchiveName;
  final int? macosArchiveSizeBytes;
  final String? macosDmgUrl;
  final String? linuxArchiveUrl;
  final String? linuxArchiveName;
  final int? linuxArchiveSizeBytes;
  final String? linuxAppImageUrl;
  final String? linuxAppImageName;
  final int? linuxAppImageSizeBytes;
  final String? sha256SumsUrl;

  /// 按当前操作系统选择最合适的下载直链，缺失时回落至 Release 网页。
  String preferredDownloadUrlForPlatform([
    String? osOverride,
    bool preferAppImage = false,
  ]) {
    final os = osOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    return switch (os) {
      'android' => apkDownloadUrl ?? releaseUrl,
      'windows' => windowsZipUrl ?? windowsInstallerUrl ?? releaseUrl,
      'macos' => macosArchiveUrl ?? macosDmgUrl ?? releaseUrl,
      'linux' => preferAppImage
          ? (linuxAppImageUrl ?? linuxArchiveUrl ?? releaseUrl)
          : (linuxArchiveUrl ?? linuxAppImageUrl ?? releaseUrl),
      _ => releaseUrl,
    };
  }

  /// 桌面端只读安装目录或手动降级下载时优先选择安装包（Windows `.exe` / macOS `.dmg` / Linux `.AppImage`）。
  String preferredFallbackDownloadUrlForPlatform([String? osOverride]) {
    final os = osOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    return switch (os) {
      'android' => apkDownloadUrl ?? releaseUrl,
      'windows' => windowsInstallerUrl ?? windowsZipUrl ?? releaseUrl,
      'macos' => macosDmgUrl ?? macosArchiveUrl ?? releaseUrl,
      'linux' => linuxAppImageUrl ?? linuxArchiveUrl ?? releaseUrl,
      _ => releaseUrl,
    };
  }
}

sealed class AppUpdateCheckResult {
  const AppUpdateCheckResult();
}

final class AppUpdateUpToDate extends AppUpdateCheckResult {
  const AppUpdateUpToDate(this.currentVersion);
  final String currentVersion;
}

final class AppUpdateAvailable extends AppUpdateCheckResult {
  const AppUpdateAvailable(this.info);
  final AppUpdateInfo info;
}

final class AppUpdateError extends AppUpdateCheckResult {
  const AppUpdateError(this.message);
  final String message;
}

/// SHA-256 校验失败异常。
class UpdateVerificationException implements Exception {
  const UpdateVerificationException(this.message);
  final String message;

  @override
  String toString() => 'UpdateVerificationException: $message';
}

/// 用户主动取消更新下载时抛出。
class UpdateCancelledException implements Exception {
  const UpdateCancelledException();

  @override
  String toString() => 'UpdateCancelledException';
}

/// 下载并校验后的结果对象。
@immutable
class DownloadedUpdateFile {
  const DownloadedUpdateFile({
    required this.filePath,
    required this.bytesWritten,
    required this.sha256Hex,
    required this.verified,
  });

  final String filePath;
  final int bytesWritten;
  final String sha256Hex;
  final bool verified;
}

/// 比较两个 SemVer 版本号（支持前导 `v`、`+build` 与 `-beta.1` 预发布段）。
int compareSemVer(String a, String b) {
  final pa = _ParsedVersion.parse(a);
  final pb = _ParsedVersion.parse(b);
  if (pa.major != pb.major) return pa.major.compareTo(pb.major);
  if (pa.minor != pb.minor) return pa.minor.compareTo(pb.minor);
  if (pa.patch != pb.patch) return pa.patch.compareTo(pb.patch);

  if (pa.prerelease.isEmpty && pb.prerelease.isEmpty) return 0;
  if (pa.prerelease.isEmpty) return 1;
  if (pb.prerelease.isEmpty) return -1;

  final len = pa.prerelease.length < pb.prerelease.length
      ? pa.prerelease.length
      : pb.prerelease.length;
  for (var i = 0; i < len; i++) {
    final segA = pa.prerelease[i];
    final segB = pb.prerelease[i];
    if (segA == segB) continue;
    final numA = int.tryParse(segA);
    final numB = int.tryParse(segB);
    if (numA != null && numB != null) return numA.compareTo(numB);
    if (numA != null) return -1;
    if (numB != null) return 1;
    return segA.compareTo(segB);
  }
  return pa.prerelease.length.compareTo(pb.prerelease.length);
}

class _ParsedVersion {
  const _ParsedVersion(this.major, this.minor, this.patch, this.prerelease);

  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  static _ParsedVersion parse(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plusIdx = s.indexOf('+');
    if (plusIdx != -1) s = s.substring(0, plusIdx);
    final dashIdx = s.indexOf('-');
    final corePart = dashIdx == -1 ? s : s.substring(0, dashIdx);
    final prePart = dashIdx == -1 ? '' : s.substring(dashIdx + 1);
    final nums = corePart.split('.');
    int numAt(int i) => i < nums.length ? (int.tryParse(nums[i]) ?? 0) : 0;
    return _ParsedVersion(
      numAt(0),
      numAt(1),
      numAt(2),
      prePart.isEmpty ? const [] : prePart.split('.'),
    );
  }
}

typedef ParsedReleaseAssets = ({
  String? apkDownloadUrl,
  String? apkAssetName,
  int? apkSizeBytes,
  String? windowsZipUrl,
  String? windowsZipName,
  int? windowsZipSizeBytes,
  String? windowsInstallerUrl,
  String? macosArchiveUrl,
  String? macosArchiveName,
  int? macosArchiveSizeBytes,
  String? macosDmgUrl,
  String? linuxArchiveUrl,
  String? linuxArchiveName,
  int? linuxArchiveSizeBytes,
  String? linuxAppImageUrl,
  String? linuxAppImageName,
  int? linuxAppImageSizeBytes,
  String? sha256SumsUrl,
});

/// 从 GitHub Releases `assets[]` 提取全平台客户端安装包链接与 `SHA256SUMS.txt`
/// （自动跳过伴随发布的 `fira-node-*` 服务端二进制包）。
ParsedReleaseAssets parseReleaseAssetLinks(List<dynamic> assets) {
  String? apkArm64Url;
  String? apkArm64Name;
  int? apkArm64Size;
  String? apkFallbackUrl;
  String? apkFallbackName;
  int? apkFallbackSize;
  String? windowsZipUrl;
  String? windowsZipName;
  int? windowsZipSizeBytes;
  String? windowsInstallerUrl;
  String? macosTarUrl;
  String? macosTarName;
  int? macosTarSizeBytes;
  String? macosZipUrl;
  String? macosZipName;
  int? macosZipSizeBytes;
  String? macosDmgUrl;
  String? linuxArchiveUrl;
  String? linuxArchiveName;
  int? linuxArchiveSizeBytes;
  String? linuxAppImageUrl;
  String? linuxAppImageName;
  int? linuxAppImageSizeBytes;
  String? sha256SumsUrl;

  for (final raw in assets) {
    if (raw is! Map<String, dynamic>) continue;
    final name = (raw['name'] as String?)?.trim() ?? '';
    final url = (raw['browser_download_url'] as String?)?.trim() ?? '';
    final size = (raw['size'] as num?)?.toInt();
    if (name.isEmpty || url.isEmpty) continue;
    final lower = name.toLowerCase();

    if (lower == 'sha256sums.txt') {
      sha256SumsUrl = url;
      continue;
    }
    // 跳过 fira-node 服务端构建产物，避免抢占桌面客户端自更新包。
    if (lower.startsWith('fira-node')) continue;

    if (lower.endsWith('.apk')) {
      if (lower.contains('arm64')) {
        apkArm64Url ??= url;
        apkArm64Name ??= name;
        apkArm64Size ??= size;
      } else {
        apkFallbackUrl ??= url;
        apkFallbackName ??= name;
        apkFallbackSize ??= size;
      }
    } else if (lower.contains('windows')) {
      if (lower.endsWith('.zip')) {
        windowsZipUrl ??= url;
        windowsZipName ??= name;
        windowsZipSizeBytes ??= size;
      } else if (lower.endsWith('.exe')) {
        windowsInstallerUrl ??= url;
      }
    } else if (lower.contains('macos')) {
      if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
        macosTarUrl ??= url;
        macosTarName ??= name;
        macosTarSizeBytes ??= size;
      } else if (lower.endsWith('.zip')) {
        macosZipUrl ??= url;
        macosZipName ??= name;
        macosZipSizeBytes ??= size;
      } else if (lower.endsWith('.dmg')) {
        macosDmgUrl ??= url;
      }
    } else if (lower.contains('linux')) {
      if (lower.endsWith('.appimage')) {
        linuxAppImageUrl ??= url;
        linuxAppImageName ??= name;
        linuxAppImageSizeBytes ??= size;
      } else if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
        linuxArchiveUrl ??= url;
        linuxArchiveName ??= name;
        linuxArchiveSizeBytes ??= size;
      }
    }
  }

  return (
    apkDownloadUrl: apkArm64Url ?? apkFallbackUrl,
    apkAssetName: apkArm64Name ?? apkFallbackName,
    apkSizeBytes: apkArm64Size ?? apkFallbackSize,
    windowsZipUrl: windowsZipUrl,
    windowsZipName: windowsZipName,
    windowsZipSizeBytes: windowsZipSizeBytes,
    windowsInstallerUrl: windowsInstallerUrl,
    macosArchiveUrl: macosTarUrl ?? macosZipUrl,
    macosArchiveName: macosTarName ?? macosZipName,
    macosArchiveSizeBytes: macosTarSizeBytes ?? macosZipSizeBytes,
    macosDmgUrl: macosDmgUrl,
    linuxArchiveUrl: linuxArchiveUrl,
    linuxArchiveName: linuxArchiveName,
    linuxArchiveSizeBytes: linuxArchiveSizeBytes,
    linuxAppImageUrl: linuxAppImageUrl,
    linuxAppImageName: linuxAppImageName,
    linuxAppImageSizeBytes: linuxAppImageSizeBytes,
    sha256SumsUrl: sha256SumsUrl,
  );
}

/// 解析 GitHub Releases JSON 列表并选出高于 [currentVersion] 的最新版本。
AppUpdateCheckResult parseReleasesPayload(
  String jsonBody, {
  String currentVersion = kFiraAppVersion,
}) {
  final decoded = jsonDecode(jsonBody);
  if (decoded is! List) return AppUpdateUpToDate(currentVersion);
  AppUpdateInfo? best;
  for (final item in decoded) {
    if (item is! Map<String, dynamic>) continue;
    if (item['draft'] == true) continue;
    final tag = (item['tag_name'] as String?)?.trim() ?? '';
    if (tag.isEmpty) continue;
    if (compareSemVer(tag, currentVersion) <= 0) continue;
    if (best != null && compareSemVer(tag, best.version) <= 0) continue;
    final assets = parseReleaseAssetLinks(
      item['assets'] is List ? item['assets'] as List<dynamic> : const [],
    );
    best = AppUpdateInfo(
      version: tag,
      releaseUrl: (item['html_url'] as String?) ?? kFiraReleasesPageUrl,
      notes: (item['body'] as String?)?.trim() ?? '',
      isPrerelease: item['prerelease'] == true,
      apkDownloadUrl: assets.apkDownloadUrl,
      apkAssetName: assets.apkAssetName,
      apkSizeBytes: assets.apkSizeBytes,
      windowsZipUrl: assets.windowsZipUrl,
      windowsZipName: assets.windowsZipName,
      windowsZipSizeBytes: assets.windowsZipSizeBytes,
      windowsInstallerUrl: assets.windowsInstallerUrl,
      macosArchiveUrl: assets.macosArchiveUrl,
      macosArchiveName: assets.macosArchiveName,
      macosArchiveSizeBytes: assets.macosArchiveSizeBytes,
      macosDmgUrl: assets.macosDmgUrl,
      linuxArchiveUrl: assets.linuxArchiveUrl,
      linuxArchiveName: assets.linuxArchiveName,
      linuxArchiveSizeBytes: assets.linuxArchiveSizeBytes,
      linuxAppImageUrl: assets.linuxAppImageUrl,
      linuxAppImageName: assets.linuxAppImageName,
      linuxAppImageSizeBytes: assets.linuxAppImageSizeBytes,
      sha256SumsUrl: assets.sha256SumsUrl,
    );
  }
  if (best == null) return AppUpdateUpToDate(currentVersion);
  return AppUpdateAvailable(best);
}

/// 查询 GitHub Releases，对比当前版本并返回最新可用发布信息。
Future<AppUpdateCheckResult> checkForFiraUpdate({
  String currentVersion = kFiraAppVersion,
  String apiUrl = kFiraReleasesApiUrl,
  HttpClient? httpClient,
}) async {
  final owned = httpClient == null;
  final client =
      httpClient ?? (HttpClient()..connectionTimeout = const Duration(seconds: 10));
  try {
    final req = await client.getUrl(Uri.parse(apiUrl));
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set(HttpHeaders.userAgentHeader, 'FiraPlayer/$currentVersion');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      return AppUpdateError('HTTP ${resp.statusCode}');
    }
    final body = await resp.transform(utf8.decoder).join();
    return parseReleasesPayload(body, currentVersion: currentVersion);
  } catch (e) {
    return AppUpdateError('$e');
  } finally {
    if (owned) client.close(force: true);
  }
}

/// 解析 `SHA256SUMS.txt` 为 `filename -> lowercase sha256 hex` 映射。
Map<String, String> parseSha256Sums(String content) {
  final map = <String, String>{};
  for (final rawLine in const LineSplitter().convert(content)) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line);
    if (match == null) continue;
    final digest = match.group(1)!.toLowerCase();
    final filename = match
        .group(2)!
        .trim()
        .replaceAll('\\', '/')
        .split('/')
        .last;
    if (filename.isNotEmpty) map[filename] = digest;
  }
  return map;
}

/// 在 `SHA256SUMS.txt` 文本中查找指定资产文件名的 SHA-256 摘要（支持大小写不敏感回退）。
String? lookupSha256ForAsset(String sumsContent, String assetName) {
  final parsed = parseSha256Sums(sumsContent);
  final target = assetName.trim().replaceAll('\\', '/').split('/').last;
  final exact = parsed[target];
  if (exact != null) return exact;
  final targetLower = target.toLowerCase();
  for (final entry in parsed.entries) {
    if (entry.key.toLowerCase() == targetLower) return entry.value;
  }
  return null;
}

/// 下载文本资产（如 `SHA256SUMS.txt`），失败返回 null。
Future<String?> fetchTextAsset(String url, {HttpClient? httpClient}) async {
  final owned = httpClient == null;
  final client =
      httpClient ?? (HttpClient()..connectionTimeout = const Duration(seconds: 10));
  try {
    final req = await client.getUrl(Uri.parse(url));
    req.followRedirects = true;
    req.maxRedirects = 8;
    req.headers.set(HttpHeaders.userAgentHeader, 'FiraPlayer/$kFiraAppVersion');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
    return await resp.transform(utf8.decoder).join();
  } catch (_) {
    return null;
  } finally {
    if (owned) client.close(force: true);
  }
}

/// 流式下载更新包到 `$destPath.part`，边下边算 SHA-256 校验，通过后原子重命名为 [destPath]。
Future<DownloadedUpdateFile> downloadAndVerifyUpdateAsset({
  required String url,
  required String destPath,
  String? expectedSha256,
  void Function(int receivedBytes, int? totalBytes)? onProgress,
  bool Function()? isCancelled,
  HttpClient? httpClient,
}) async {
  final uri = Uri.parse(url);
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw FormatException('Unsupported download URI scheme: ${uri.scheme}');
  }

  final destFile = File(destPath);
  if (!destFile.parent.existsSync()) {
    destFile.parent.createSync(recursive: true);
  }
  final partFile = File('$destPath.part');
  if (partFile.existsSync()) partFile.deleteSync();

  final owned = httpClient == null;
  final client =
      httpClient ?? (HttpClient()..connectionTimeout = const Duration(seconds: 15));
  final hasher = StreamingSha256();
  IOSink? sink;

  try {
    if (isCancelled?.call() == true) throw const UpdateCancelledException();
    final req = await client.getUrl(uri);
    req.followRedirects = true;
    req.maxRedirects = 8;
    req.headers.set(HttpHeaders.userAgentHeader, 'FiraPlayer/$kFiraAppVersion');
    final resp = await req.close().timeout(const Duration(seconds: 30));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }

    final total = resp.contentLength >= 0 ? resp.contentLength : null;
    var received = 0;
    sink = partFile.openWrite();
    await for (final chunk in resp) {
      if (isCancelled?.call() == true) throw const UpdateCancelledException();
      sink.add(chunk);
      hasher.add(chunk);
      received += chunk.length;
      onProgress?.call(received, total);
    }
    await sink.flush();
    await sink.close();
    sink = null;

    if (isCancelled?.call() == true) throw const UpdateCancelledException();
    final actualSha = hasher.digestHex();
    final expected = expectedSha256?.trim().toLowerCase();
    var verified = false;
    if (expected != null && expected.isNotEmpty) {
      if (actualSha != expected) {
        if (partFile.existsSync()) partFile.deleteSync();
        throw UpdateVerificationException(
          'SHA-256 mismatch: expected $expected, got $actualSha',
        );
      }
      verified = true;
    }

    if (destFile.existsSync()) destFile.deleteSync();
    partFile.renameSync(destPath);

    return DownloadedUpdateFile(
      filePath: destPath,
      bytesWritten: received,
      sha256Hex: actualSha,
      verified: verified,
    );
  } catch (_) {
    await sink?.close();
    if (partFile.existsSync()) {
      try {
        partFile.deleteSync();
      } catch (_) {}
    }
    rethrow;
  } finally {
    if (owned) client.close(force: true);
  }
}

/// 持久化「跳过此版本」偏好存储。
class UpdatePreferencesStore {
  const UpdatePreferencesStore({this.overrideDir});

  final Directory? overrideDir;

  Future<File?> _file() async {
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      final dir = Directory('${root.path}${Platform.pathSeparator}fira_updater');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}skipped_version.txt');
    } catch (_) {
      return null;
    }
  }

  Future<String?> getSkippedVersion() async {
    try {
      final f = await _file();
      if (f == null || !f.existsSync()) return null;
      final v = f.readAsStringSync().trim();
      return v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  Future<void> setSkippedVersion(String? version) async {
    try {
      final f = await _file();
      if (f == null) return;
      final trimmed = version?.trim() ?? '';
      if (trimmed.isEmpty) {
        if (f.existsSync()) f.deleteSync();
      } else {
        f.writeAsStringSync(trimmed, flush: true);
      }
    } catch (_) {}
  }

  Future<bool> isVersionSkipped(String version) async {
    final skipped = await getSkippedVersion();
    if (skipped == null) return false;
    return compareSemVer(skipped, version) == 0;
  }
}

/// Android 原生 APK 安装通道（对接 `MainActivity.kt` 的 `FileProvider`）。
class AndroidApkInstaller {
  const AndroidApkInstaller({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('dev.fira.player/updater');

  final MethodChannel _channel;

  Future<bool> canRequestPackageInstalls() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('canRequestPackageInstalls')) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openInstallPermissionSettings() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>(
            'openInstallPermissionSettings',
          )) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> installApk(String path) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('installApk', {
            'path': path,
          })) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// 纯 Dart 流式 FIPS 180-4 SHA-256 实现（零三方包依赖）。
class StreamingSha256 {
  final Uint32List _h = Uint32List.fromList(const [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ]);
  final Uint8List _block = Uint8List(64);
  int _blockLen = 0;
  int _totalBytes = 0;

  static const List<int> _k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  void add(List<int> data) {
    var offset = 0;
    while (offset < data.length) {
      final take = (64 - _blockLen).clamp(0, data.length - offset);
      for (var i = 0; i < take; i++) {
        _block[_blockLen + i] = data[offset + i] & 0xFF;
      }
      _blockLen += take;
      offset += take;
      _totalBytes += take;
      if (_blockLen == 64) {
        _compress(_block);
        _blockLen = 0;
      }
    }
  }

  String digestHex() {
    final bitLen = _totalBytes * 8;
    final pad = Uint8List(64);
    var pLen = _blockLen;
    for (var i = 0; i < pLen; i++) {
      pad[i] = _block[i];
    }
    pad[pLen++] = 0x80;
    if (pLen > 56) {
      _compress(pad);
      pad.fillRange(0, 64, 0);
      pLen = 0;
    }
    final high = (bitLen ~/ 0x100000000) & 0xFFFFFFFF;
    final low = bitLen & 0xFFFFFFFF;
    pad[56] = (high >> 24) & 0xFF;
    pad[57] = (high >> 16) & 0xFF;
    pad[58] = (high >> 8) & 0xFF;
    pad[59] = high & 0xFF;
    pad[60] = (low >> 24) & 0xFF;
    pad[61] = (low >> 16) & 0xFF;
    pad[62] = (low >> 8) & 0xFF;
    pad[63] = low & 0xFF;
    _compress(pad);

    final out = StringBuffer();
    for (final word in _h) {
      out.write(word.toRadixString(16).padLeft(8, '0'));
    }
    return out.toString();
  }

  static int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xFFFFFFFF;

  void _compress(Uint8List chunk) {
    final w = Uint32List(64);
    for (var i = 0; i < 16; i++) {
      w[i] =
          ((chunk[i * 4] << 24) |
              (chunk[i * 4 + 1] << 16) |
              (chunk[i * 4 + 2] << 8) |
              chunk[i * 4 + 3]) &
          0xFFFFFFFF;
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
    }
    var a = _h[0], b = _h[1], c = _h[2], d = _h[3];
    var e = _h[4], f = _h[5], g = _h[6], h = _h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
      final temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xFFFFFFFF;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xFFFFFFFF;
      h = g; g = f; f = e; e = (d + temp1) & 0xFFFFFFFF;
      d = c; c = b; b = a; a = (temp1 + temp2) & 0xFFFFFFFF;
    }
    _h[0] = (_h[0] + a) & 0xFFFFFFFF;
    _h[1] = (_h[1] + b) & 0xFFFFFFFF;
    _h[2] = (_h[2] + c) & 0xFFFFFFFF;
    _h[3] = (_h[3] + d) & 0xFFFFFFFF;
    _h[4] = (_h[4] + e) & 0xFFFFFFFF;
    _h[5] = (_h[5] + f) & 0xFFFFFFFF;
    _h[6] = (_h[6] + g) & 0xFFFFFFFF;
    _h[7] = (_h[7] + h) & 0xFFFFFFFF;
  }
}

/// 计算字节数组的 SHA-256 十六进制摘要（小写 64 字符）。
String computeSha256Hex(List<int> bytes) =>
    (StreamingSha256()..add(bytes)).digestHex();

/// 流式计算文件的 SHA-256 十六进制摘要。
Future<String> computeFileSha256Hex(File file) async {
  final hasher = StreamingSha256();
  await for (final chunk in file.openRead()) {
    hasher.add(chunk);
  }
  return hasher.digestHex();
}
