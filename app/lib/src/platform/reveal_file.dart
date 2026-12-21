import 'dart:io';

/// 当前平台是否支持在系统文件管理器中定位文件。
bool get canRevealFiles => !Platform.isAndroid && !Platform.isIOS;

/// 在系统文件管理器中定位并选中指定本地文件。
Future<bool> revealFile(String path) async {
  if (path.isEmpty || !canRevealFiles) return false;
  try {
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [
        '/select,',
        path,
      ], mode: ProcessStartMode.detached);
      return true;
    }
    if (Platform.isMacOS) {
      await Process.start('open', [
        '-R',
        path,
      ], mode: ProcessStartMode.detached);
      return true;
    }
    if (Platform.isLinux) {
      final dir = File(path).parent.path;
      await Process.start('xdg-open', [
        dir.isEmpty ? path : dir,
      ], mode: ProcessStartMode.detached);
      return true;
    }
  } catch (_) {
    return false;
  }
  return false;
}