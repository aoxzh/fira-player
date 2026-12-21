// GitHub Releases 应用内更新检查器（复用自 Lekis app_updater.dart，纯 dart:io）。

import 'dart:convert';
import 'dart:io';

/// 当前应用版本号（与 pubspec.yaml 保持一致）。
const String kFiraAppVersion = '0.1.0-alpha.1';

const String kFiraReleasesApiUrl =
    'https://api.github.com/repos/aoxzh/fireplayer/releases?per_page=10';
const String kFiraReleasesPageUrl =
    'https://github.com/aoxzh/fireplayer/releases';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.releaseUrl,
    required this.notes,
    required this.isPrerelease,
  });

  final String version;
  final String releaseUrl;
  final String notes;
  final bool isPrerelease;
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

/// 比较两个 SemVer 版本号（支持前导 `v` 与 `-alpha.1` 预发布段）。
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

/// 查询 GitHub Releases，对比当前版本并返回最新可用发布信息。
Future<AppUpdateCheckResult> checkForFiraUpdate({
  String currentVersion = kFiraAppVersion,
  String apiUrl = kFiraReleasesApiUrl,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(Uri.parse(apiUrl));
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set(HttpHeaders.userAgentHeader, 'FiraPlayer/$currentVersion');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      return AppUpdateError('HTTP ${resp.statusCode}');
    }
    final body = await resp.transform(utf8.decoder).join();
    final decoded = jsonDecode(body);
    if (decoded is! List) {
      return const AppUpdateUpToDate(kFiraAppVersion);
    }
    AppUpdateInfo? best;
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      if (item['draft'] == true) continue;
      final tag = (item['tag_name'] as String?)?.trim() ?? '';
      if (tag.isEmpty) continue;
      if (compareSemVer(tag, currentVersion) <= 0) continue;
      if (best != null && compareSemVer(tag, best.version) <= 0) continue;
      best = AppUpdateInfo(
        version: tag,
        releaseUrl: (item['html_url'] as String?) ?? kFiraReleasesPageUrl,
        notes: (item['body'] as String?)?.trim() ?? '',
        isPrerelease: item['prerelease'] == true,
      );
    }
    if (best == null) return AppUpdateUpToDate(currentVersion);
    return AppUpdateAvailable(best);
  } catch (e) {
    return AppUpdateError('$e');
  } finally {
    client.close(force: true);
  }
}