// 外部浏览器打开工具（用于 Plex PIN 网页授权），仅允许 http/https 链接。

import 'dart:io';

/// 在系统默认浏览器中打开 [url]。
///
/// 仅接受 http/https 链接；Android / iOS 等无桌面进程权限的平台返回 false，
/// 调用方应同时展示可复制的授权链接作为兜底。
Future<bool> openExternalUrl(String url) async {
  final trimmed = url.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
    return false;
  }
  try {
    if (Platform.isWindows) {
      await Process.start(
        'rundll32',
        ['url.dll,FileProtocolHandler', trimmed],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (Platform.isMacOS) {
      await Process.start('open', [trimmed], mode: ProcessStartMode.detached);
      return true;
    }
    if (Platform.isLinux) {
      await Process.start('xdg-open', [trimmed], mode: ProcessStartMode.detached);
      return true;
    }
  } catch (_) {
    return false;
  }
  return false;
}
