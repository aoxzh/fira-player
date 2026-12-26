// Mobile cellular (non-WiFi) streaming data guard for non-local remote streams.
// Uses zero additional pub packages: queries optional native platform channel
// (`isActiveNetworkMetered`) with pure-Dart `NetworkInterface.list()` cellular
// interface classification fallback (Android `rmnet*`/`ccmni*`/`wwan*`, iOS `pdp_ip*`).

import 'dart:io' show NetworkInterface, Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';

/// Shared SQLite setting key gating cellular playback warnings (default `true`).
const String kCellularWarnEnabledSettingKey = 'playback.cellular_warn_enabled';

/// User choice returned by [showPlayerCellularGuardDialog].
enum CellularGuardDecision {
  continuePlayback,
  dontAskAgain,
  exitPlayer,
}

/// Parses `playback.cellular_warn_enabled` setting text (defaults to `true`).
bool isCellularWarnEnabledFromRaw(String? raw) {
  final normalized = raw?.trim().toLowerCase();
  if (normalized == null || normalized.isEmpty) return true;
  return normalized != 'false' &&
      normalized != '0' &&
      normalized != 'no' &&
      normalized != 'off';
}

/// Returns `true` when [target] streams over the network rather than a local
/// on-device file (`viaProxy == true` or non-loopback `http(s)/rtsp/rtmp/dav/smb`).
bool isRemotePlaybackTarget(FiraPlaybackTarget target) {
  if (target.viaProxy) return true;
  final raw = target.uri.trim();
  if (raw.isEmpty) return false;
  final lower = raw.toLowerCase();
  if (lower.startsWith('file://') ||
      lower.startsWith('content://') ||
      lower.startsWith('bd://') ||
      lower.startsWith('dvd://')) {
    return false;
  }
  final parsed = Uri.tryParse(raw);
  if (parsed == null || !parsed.hasScheme) return false;
  const remoteSchemes = {'http', 'https', 'rtsp', 'rtmp', 'dav', 'smb', 'ftp', 'sftp'};
  if (!remoteSchemes.contains(parsed.scheme.toLowerCase())) return false;
  final host = parsed.host.toLowerCase();
  if (host == '127.0.0.1' || host == 'localhost' || host == '::1') {
    return false;
  }
  return true;
}

/// Classifies active non-loopback network interface names as cellular (`true`)
/// or Wi-Fi / wired / unknown (`false`).
///
/// - Wi-Fi / Ethernet (`wlan*`, `wifi*`, `eth*`, `en0`, `en1`, `ap*`) wins immediately.
/// - Cellular (`rmnet*`, `ccmni*`, `pdp_ip*`, `pdp*`, `wwan*`, `seth_lte*`,
///   `clat*`, `v4-rmnet*`, `mobile*`) returns `true` when no Wi-Fi/LAN is active.
bool classifyInterfacesAsCellular(Iterable<String> interfaceNames) {
  var hasWifiOrLan = false;
  var hasCellular = false;
  for (final raw in interfaceNames) {
    final name = raw.trim().toLowerCase();
    if (name.isEmpty || name == 'lo' || name.startsWith('lo')) continue;
    if (name.startsWith('wlan') ||
        name.startsWith('wifi') ||
        name.startsWith('swlan') ||
        name.startsWith('eth') ||
        name == 'en0' ||
        name == 'en1') {
      hasWifiOrLan = true;
      break;
    }
    if (name.startsWith('rmnet') ||
        name.startsWith('v4-rmnet') ||
        name.startsWith('ccmni') ||
        name.startsWith('pdp_ip') ||
        name.startsWith('pdp') ||
        name.startsWith('wwan') ||
        name.startsWith('seth_lte') ||
        name.startsWith('clat') ||
        name.startsWith('mobile')) {
      hasCellular = true;
    }
  }
  return !hasWifiOrLan && hasCellular;
}

/// Per-session cellular streaming data guard for mobile platforms (Android/iOS).
class PlayerCellularGuard {
  PlayerCellularGuard({
    bool? isMobilePlatformOverride,
    this.cellularCheckerOverride,
    this.interfaceNamesLoaderOverride,
    MethodChannel? platformChannel,
  }) : _isMobileOverride = isMobilePlatformOverride,
       _channel = platformChannel ?? const MethodChannel('dev.fira.player/platform');

  final bool? _isMobileOverride;
  final Future<bool> Function()? cellularCheckerOverride;
  final Future<List<String>> Function()? interfaceNamesLoaderOverride;
  final MethodChannel _channel;

  bool _confirmedThisSession = false;

  bool get isConfirmedThisSession => _confirmedThisSession;

  bool get isMobilePlatform =>
      _isMobileOverride ?? (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  void markConfirmedForSession() {
    _confirmedThisSession = true;
  }

  /// Checks whether the device is currently using a metered/cellular connection.
  Future<bool> isOnCellularNetwork() async {
    if (!isMobilePlatform) return false;
    if (cellularCheckerOverride != null) {
      return cellularCheckerOverride!();
    }

    // 1. Optional native platform channel check (if host implements it).
    if (interfaceNamesLoaderOverride == null) {
      try {
        final metered = await _channel.invokeMethod<bool>(
          'isActiveNetworkMetered',
        );
        if (metered != null) return metered;
      } catch (_) {}
    }

    // 2. Zero-dependency `dart:io` NetworkInterface classification fallback.
    try {
      final List<String> names;
      if (interfaceNamesLoaderOverride != null) {
        names = await interfaceNamesLoaderOverride!();
      } else {
        final interfaces = await NetworkInterface.list(
          includeLoopback: false,
          includeLinkLocal: false,
        );
        names = [
          for (final nic in interfaces)
            if (nic.addresses.isNotEmpty) nic.name,
        ];
      }
      return classifyInterfacesAsCellular(names);
    } catch (_) {
      return false;
    }
  }

  /// Returns `true` when playback should pause and ask the user before streaming
  /// [target] over cellular data.
  Future<bool> shouldPromptForTarget({
    required FiraCoreService core,
    required FiraPlaybackTarget target,
  }) async {
    if (_confirmedThisSession) return false;
    if (!isMobilePlatform) return false;
    if (!isRemotePlaybackTarget(target)) return false;
    try {
      final raw = await core.getSetting(kCellularWarnEnabledSettingKey);
      if (!isCellularWarnEnabledFromRaw(raw)) return false;
    } catch (_) {}
    return isOnCellularNetwork();
  }

  /// Persists `playback.cellular_warn_enabled = 'false'` and marks session confirmed.
  Future<void> disableFutureWarnings(FiraCoreService core) async {
    _confirmedThisSession = true;
    try {
      await core.setSetting(kCellularWarnEnabledSettingKey, 'false');
    } catch (_) {}
  }
}

/// Touch + DPAD-focusable cellular data warning dialog shown once per session
/// when streaming remote video over a non-WiFi mobile network.
Future<CellularGuardDecision> showPlayerCellularGuardDialog(
  BuildContext context,
) async {
  final locale = Localizations.localeOf(context);
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';

  final (
    String title,
    String body,
    String continueLabel,
    String dontAskLabel,
    String exitLabel,
  ) = switch (locale.languageCode) {
    'zh' when isHant => (
      '正在使用行動網路播放',
      '目前未連線 Wi-Fi，串流播放遠端影片可能會消耗大量行動數據流量。',
      '繼續使用行動網路',
      '不再提示',
      '退出播放',
    ),
    'zh' => (
      '正在使用移动网络播放',
      '当前未连接 Wi-Fi，串流播放远端视频可能会消耗大量蜂窝数据流量。',
      '继续使用移动网络',
      '不再提示',
      '退出播放',
    ),
    'ja' => (
      'モバイルデータ通信で再生中',
      'Wi-Fi に接続されていません。リモート動画の再生は大量のデータ通信量を消費する可能性があります。',
      'モバイル通信で続行',
      '今後表示しない',
      '終了',
    ),
    _ => (
      'Streaming on Cellular Data',
      'You are not connected to Wi-Fi. Streaming remote video may use significant mobile data.',
      'Continue on Cellular',
      "Don't Ask Again",
      'Exit',
    ),
  };

  final result = await showDialog<CellularGuardDecision>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => FocusTraversalGroup(
      child: AlertDialog(
        key: const Key('cellular_guard_dialog'),
        icon: const Icon(
          Icons.signal_cellular_alt_rounded,
          color: FiraPalette.darkFlameGold,
          size: 32,
        ),
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            key: const Key('cellular_guard_exit_btn'),
            onPressed: () =>
                Navigator.of(ctx).pop(CellularGuardDecision.exitPlayer),
            child: Text(exitLabel),
          ),
          OutlinedButton(
            key: const Key('cellular_guard_dont_ask_btn'),
            onPressed: () =>
                Navigator.of(ctx).pop(CellularGuardDecision.dontAskAgain),
            child: Text(dontAskLabel),
          ),
          FilledButton(
            key: const Key('cellular_guard_continue_btn'),
            autofocus: true,
            onPressed: () =>
                Navigator.of(ctx).pop(CellularGuardDecision.continuePlayback),
            child: Text(continueLabel),
          ),
        ],
      ),
    ),
  );
  return result ?? CellularGuardDecision.exitPlayer;
}
