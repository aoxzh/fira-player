// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Payload router and Settings entry card for Ephemeral QR-Code LAN Phone Push.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart' show FiraUserProfile;
import '../../l10n/generated/app_localizations.dart';
import '../anime/community_sources_consent.dart'
    show communityAppStoreChannelProvider, kFiraIsAppStoreBuild;
import '../iptv/iptv_service.dart' show iptvStateProvider;
import '../player/video_player_page.dart';
import '../plugins/plugin_l10n.dart' show pluginText;
import '../settings/settings_card_primitives.dart';
import 'lan_push_qr_dialog.dart';

String _sanitizeRouterError(Object error) {
  final raw = '$error'.trim();
  final firstLine = raw.split('\n').first.trim();
  final stripped = firstLine.replaceFirst(
    RegExp(r'^(?:StateError|Bad state|FormatException|Exception):\s*'),
    '',
  );
  return stripped.length > 140 ? '${stripped.substring(0, 140)}…' : stripped;
}

/// Routes a validated [LanPushPayload] received from a phone browser.
///
/// Enforces Kids Mode isolation, App Store channel gating (both compile-time
/// [kFiraIsAppStoreBuild] and [communityAppStoreChannelProvider]), strict URL
/// scheme validation, and closes the ephemeral QR dialog before pushing
/// [VideoPlayerPage] on `stream_url`.
Future<void> routeLanPushPayload(
  BuildContext context,
  WidgetRef ref,
  LanPushPayload payload, {
  VoidCallback? onCloseDialog,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final value = payload.value.trim();
  if (value.isEmpty) return;

  FiraUserProfile? activeProfile;
  try {
    activeProfile = await ref.read(activeFamilyProfileProvider.future);
  } catch (_) {
    activeProfile = ref.read(activeFamilyProfileProvider).asData?.value;
  }
  final isKids = activeProfile?.isKids ?? false;
  if (isKids) {
    if (context.mounted) {
      // TODO(l10n-051): migrate lanPushKidsBlocked to ARB
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            pluginText(
              context,
              en: 'LAN phone push is disabled in Kids Mode.',
              zhHans: '儿童模式下已禁用局域网手机推送。',
              zhHant: '兒童模式下已停用區域網路手機推送。',
              ja: 'キッズモードでは LAN スマホ送信は無効です。',
            ),
          ),
        ),
      );
    }
    return;
  }

  final isAppStore =
      kFiraIsAppStoreBuild || ref.read(communityAppStoreChannelProvider);

  switch (payload.kind) {
    case 'stream_url':
      final uri = Uri.tryParse(value);
      final scheme = uri?.scheme.toLowerCase() ?? '';
      const allowed = {'http', 'https', 'rtsp', 'rtmp', 'rtmps', 'rtp', 'udp'};
      if (uri == null || !allowed.contains(scheme)) {
        if (context.mounted) {
          // TODO(l10n-051): migrate lanPushInvalidStreamScheme to ARB
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'Rejected invalid stream URL scheme.',
                  zhHans: '已拒绝不支持的流媒体协议链接。',
                  zhHant: '已拒絕不支援的串流協定連結。',
                  ja: '無効なストリーム URL スキームのため拒否されました。',
                ),
              ),
            ),
          );
        }
        return;
      }
      if (!context.mounted) return;
      // Pop the QR dialog first so the ephemeral LAN HTTP server shuts down
      // immediately before launching video playback.
      if (onCloseDialog != null) {
        onCloseDialog();
      } else if (ModalRoute.of(context) is DialogRoute &&
          Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!context.mounted) return;
      final label = (payload.fileName?.trim().isNotEmpty ?? false)
          ? payload.fileName!.trim()
          : (uri.host.isNotEmpty ? uri.host : 'LAN Stream');
      final target = FiraPlaybackTarget(
        itemId: 0,
        itemUid: 'lan_push:$value',
        title: label,
        uri: value,
        viaProxy: false,
        container: '',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 0,
      );
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => VideoPlayerPage(target: target),
          ),
        ),
      );

    case 'iptv_url':
      if (isAppStore) return;
      try {
        await ref
            .read(iptvStateProvider.notifier)
            .importM3uUrl(
              name: payload.fileName?.trim().isNotEmpty == true
                  ? payload.fileName!.trim()
                  : 'LAN IPTV',
              url: value,
            );
        if (context.mounted) {
          // TODO(l10n-051): migrate lanPushIptvImported to ARB
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'IPTV playlist imported from phone.',
                  zhHans: '已从手机导入 IPTV 播放列表。',
                  zhHant: '已從手機匯入 IPTV 播放清單。',
                  ja: 'スマホから IPTV プレイリストをインポートしました。',
                ),
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          // TODO(l10n-051): migrate lanPushIptvFailed to ARB
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'IPTV import failed: ${_sanitizeRouterError(e)}',
                  zhHans: 'IPTV 导入失败：${_sanitizeRouterError(e)}',
                  zhHant: 'IPTV 匯入失敗：${_sanitizeRouterError(e)}',
                  ja: 'IPTV のインポートに失敗しました: ${_sanitizeRouterError(e)}',
                ),
              ),
            ),
          );
        }
      }

    case 'iptv_text':
      if (isAppStore) return;
      try {
        await ref
            .read(iptvStateProvider.notifier)
            .importM3uText(
              name: payload.fileName?.trim().isNotEmpty == true
                  ? payload.fileName!.trim()
                  : 'LAN IPTV',
              content: value,
            );
        if (context.mounted) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'IPTV playlist imported from phone.',
                  zhHans: '已从手机导入 IPTV 播放列表。',
                  zhHant: '已從手機匯入 IPTV 播放清單。',
                  ja: 'スマホから IPTV プレイリストをインポートしました。',
                ),
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'IPTV import failed: ${_sanitizeRouterError(e)}',
                  zhHans: 'IPTV 导入失败：${_sanitizeRouterError(e)}',
                  zhHant: 'IPTV 匯入失敗：${_sanitizeRouterError(e)}',
                  ja: 'IPTV のインポートに失敗しました: ${_sanitizeRouterError(e)}',
                ),
              ),
            ),
          );
        }
      }

    case 'subtitle_file':
      final rawName = (payload.fileName ?? 'subtitle.srt')
          .split(RegExp(r'[/\\]'))
          .last
          .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final safeName = rawName.isEmpty ? 'subtitle.srt' : rawName;
      try {
        final dir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}fira_lan_push_subs',
        );
        if (!dir.existsSync()) {
          await dir.create(recursive: true);
        }
        final outFile = File(
          '${dir.path}${Platform.pathSeparator}$safeName',
        );
        await outFile.writeAsString(value, flush: true);
        await Clipboard.setData(ClipboardData(text: outFile.path));
        if (context.mounted) {
          // TODO(l10n-051): migrate lanPushSubtitleSaved to ARB
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'Subtitle saved: $safeName',
                  zhHans: '字幕已保存：$safeName',
                  zhHant: '字幕已儲存：$safeName',
                  ja: '字幕を保存しました: $safeName',
                ),
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          // TODO(l10n-051): migrate lanPushSubtitleFailed to ARB
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'Subtitle save failed: ${_sanitizeRouterError(e)}',
                  zhHans: '字幕保存失败：${_sanitizeRouterError(e)}',
                  zhHant: '字幕儲存失敗：${_sanitizeRouterError(e)}',
                  ja: '字幕の保存に失敗しました: ${_sanitizeRouterError(e)}',
                ),
              ),
            ),
          );
        }
      }

    case 'server_url':
      await Clipboard.setData(ClipboardData(text: value));
      if (context.mounted) {
        // TODO(l10n-051): migrate lanPushServerUrlCopied to ARB
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              pluginText(
                context,
                en: 'Server URL copied. Paste it in Sources to connect.',
                zhHans: '服务器地址已复制，请在片源页面粘贴连接。',
                zhHant: '伺服器位址已複製，請在片源頁面貼上連線。',
                ja: 'サーバーアドレスをコピーしました。ソース画面に貼り付けて接続してください。',
              ),
            ),
          ),
        );
      }

    case 'tmdb_key':
      try {
        await ref.read(firaCoreProvider).setTmdbApiKey(value);
        if (context.mounted) {
          // TODO(l10n-051): migrate lanPushTmdbSaved to ARB
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'TMDB API key saved.',
                  zhHans: 'TMDB API 密钥已保存。',
                  zhHant: 'TMDB API 金鑰已儲存。',
                  ja: 'TMDB API キーを保存しました。',
                ),
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          // TODO(l10n-051): migrate lanPushTmdbFailed to ARB
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                pluginText(
                  context,
                  en: 'Failed to save TMDB key: ${_sanitizeRouterError(e)}',
                  zhHans: '保存 TMDB 密钥失败：${_sanitizeRouterError(e)}',
                  zhHant: '儲存 TMDB 金鑰失敗：${_sanitizeRouterError(e)}',
                  ja: 'TMDB キーの保存に失敗しました: ${_sanitizeRouterError(e)}',
                ),
              ),
            ),
          );
        }
      }
  }
}

/// Compact Settings entry card launching [LanPushQrDialog].
///
/// Hidden while Kids Mode is active; passes `allowIptv` gated by both
/// [kFiraIsAppStoreBuild] and [communityAppStoreChannelProvider].
class LanPushSettingsEntryCard extends ConsumerWidget {
  const LanPushSettingsEntryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeProfile = ref.watch(activeFamilyProfileProvider).asData?.value;
    final isKids = activeProfile?.isKids ?? false;
    if (isKids) return const SizedBox.shrink();

    final isAppStore =
        kFiraIsAppStoreBuild || ref.watch(communityAppStoreChannelProvider);
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    return SettingsCardSurface(
      key: const Key('settings_lan_push_card'),
      padding: EdgeInsets.zero,
      child: SettingsInteractiveRow(
        key: const Key('settings_lan_push_row'),
        icon: Icons.qr_code_2_rounded,
        title: l10n?.lanPushTitle ?? 'Send from Phone (LAN QR)',
        subtitle:
            l10n?.lanPushSubtitle ??
            'Scan with your phone camera on the same Wi-Fi to send URLs, subtitles, server addresses, or a TMDB key.',
        onTap: () => unawaited(
          showDialog<void>(
            context: context,
            barrierDismissible: true,
            builder: (dialogCtx) => LanPushQrDialog(
              core: ref.read(firaCoreProvider),
              allowIptv: !isAppStore && !isKids,
              onPayloadReceived: (payload) => unawaited(
                routeLanPushPayload(
                  context,
                  ref,
                  payload,
                  onCloseDialog: () {
                    if (dialogCtx.mounted &&
                        Navigator.of(dialogCtx).canPop()) {
                      Navigator.of(dialogCtx).pop();
                    }
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
