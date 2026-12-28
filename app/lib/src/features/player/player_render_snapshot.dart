// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Captures a sanitized first-frame `libmpv` render snapshot into [CrashBlackbox].

import 'package:media_kit/media_kit.dart';

import '../settings/crash_blackbox.dart';

/// Queries non-sensitive `libmpv` renderer metadata and persists it into
/// [CrashBlackbox] without risking playback interruption.
Future<void> recordFirstFrameRenderSnapshot(
  Player player,
  VideoParams videoParams,
  int width,
  int? height,
) async {
  String vo = '';
  String hwdec = '';
  String? hwdecCurrent;
  final platform = player.platform;
  if (platform is NativePlayer) {
    Future<String> safeGet(String prop) async {
      try {
        return (await platform.getProperty(prop)).trim();
      } catch (_) {
        return '';
      }
    }

    vo = await safeGet('current-vo');
    hwdec = await safeGet('hwdec');
    final activeHw = await safeGet('hwdec-current');
    hwdecCurrent = activeHw.isEmpty ? null : activeHw;
  }
  await CrashBlackbox.instance.recordRenderSnapshot(
    MpvRenderSnapshot(
      vo: vo,
      hwdec: hwdec,
      hwdecCurrent: hwdecCurrent,
      pixelFormat: videoParams.pixelformat,
      width: width,
      height: height,
      colorPrimaries: videoParams.primaries,
      colorTransfer: videoParams.gamma,
    ),
  );
}
