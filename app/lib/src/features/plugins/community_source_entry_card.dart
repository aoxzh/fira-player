// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Plugins page entry card for Community Source Bridge.
// Strictly hidden on App Store builds and whenever Kids Mode is active.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../anime/community_sources_consent.dart'
    show communityAppStoreChannelProvider, kFiraIsAppStoreBuild;
import '../player/video_player_page.dart';
import '../settings/settings_card_primitives.dart';
import '../sources/lan_push_qr_dialog.dart'
    show LanPushDialogMode, LanPushQrDialog;
import 'community_source_browser_page.dart';
import 'community_source_disclaimer_dialog.dart'
    show CommunityUnofficialBadge;
import 'community_source_service.dart'
    show CommunitySourceService, communitySourceServiceProvider;
import 'plugin_l10n.dart' show pluginText;

/// Deterministic 32-bit FNV-1a hex UID for community stream URLs so resume and
/// bookmark identity remain stable across Dart VM restarts (unlike `hashCode`).
String communityStreamItemUid(String url) {
  var hash = 0x811c9dc5;
  for (final unit in url.trim().codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return 'community:${hash.toRadixString(16).padLeft(8, '0')}';
}

/// Allowed `lan_push` payload kinds accepted by the Community Source Bridge QR
/// import dialog.
bool isAcceptedCommunityQrPayloadKind(String kind) =>
    kind == 'community_source' || kind == 'server_url' || kind == 'stream_url';

/// Entry card launching [CommunitySourceBrowserPage] from `PluginsPage`.
///
/// Renders `SizedBox.shrink()` when [kFiraIsAppStoreBuild], the App Store
/// channel override, or Kids Mode is active.
class CommunitySourceEntryCard extends ConsumerWidget {
  const CommunitySourceEntryCard({super.key, this.channel});

  final String? channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAppStoreChannel = ref.watch(communityAppStoreChannelProvider);
    if (kFiraIsAppStoreBuild ||
        isAppStoreChannel ||
        channel == 'app_store') {
      return const SizedBox.shrink();
    }
    final activeProfile = ref.watch(activeFamilyProfileProvider).asData?.value;
    final isKids = activeProfile?.isKids ?? false;
    if (isKids) return const SizedBox.shrink();

    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.lg),
      child: SettingsCardSurface(
        key: const Key('plugins_community_bridge_entry_card'),
        padding: EdgeInsets.zero,
        child: SettingsInteractiveRow(
          key: const Key('plugins_community_bridge_entry_row'),
          icon: Icons.hub_outlined,
          title: l10n?.communityBridgeTitle ?? 'Community Source Bridge',
          subtitle:
              l10n?.communityUnofficialBannerBody ??
              'User-supplied third-party feeds · Not affiliated with, verified, or hosted by FirePlayer.',
          badge: const CommunityUnofficialBadge(compact: true),
          onTap: () {
            final service = ref.read(communitySourceServiceProvider);
            unawaited(
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CommunitySourceBrowserPage(
                    service: service,
                    isKidsMode: isKids,
                    onPlayStream: ({
                      required String title,
                      required String url,
                      required String sourceName,
                    }) {
                      unawaited(
                        _launchValidatedStream(
                          context: context,
                          service: service,
                          title: title,
                          url: url,
                          sourceName: sourceName,
                        ),
                      );
                    },
                    onOpenQrImport: (ctx) {
                      final core = ref.read(firaCoreProvider);
                      return showDialog<String>(
                        context: ctx,
                        barrierDismissible: true,
                        builder: (dialogCtx) => LanPushQrDialog(
                          core: core,
                          mode: LanPushDialogMode.push,
                          allowIptv: false,
                          allowCommunitySource: true,
                          onPayloadReceived: (payload) {
                            if (!dialogCtx.mounted) return;
                            final trimmed = payload.value.trim();
                            if (trimmed.isEmpty) return;
                            if (!isAcceptedCommunityQrPayloadKind(
                              payload.kind,
                            )) {
                              // TODO(l10n-051): migrate communityQrUnsupportedKind to ARB
                              ScaffoldMessenger.maybeOf(dialogCtx)?.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    pluginText(
                                      dialogCtx,
                                      en: 'Unsupported QR payload type for Community Sources.',
                                      zhHans: '该二维码数据类型不适用于社区源导入。',
                                      zhHant: '此 QR Code 資料類型不適用於社群來源匯入。',
                                      ja: 'この QR データ種別はコミュニティソースのインポートに対応していません。',
                                    ),
                                  ),
                                ),
                              );
                              return;
                            }
                            Navigator.of(dialogCtx).pop(trimmed);
                          },
                        ),
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  static Future<void> _launchValidatedStream({
    required BuildContext context,
    required CommunitySourceService service,
    required String title,
    required String url,
    required String sourceName,
  }) async {
    try {
      final validated = await service.httpClient.ssrfGuard.validateUrlString(
        url,
      );
      if (!context.mounted) return;
      final safeUrl = validated.toString();
      final target = FiraPlaybackTarget(
        itemId: 0,
        itemUid: communityStreamItemUid(safeUrl),
        title: title,
        subtitle: sourceName,
        uri: safeUrl,
        viaProxy: false,
        container: safeUrl.toLowerCase().contains('.m3u8') ? 'hls' : 'mp4',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 0,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(target: target),
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      // TODO(l10n-051): migrate communityStreamBlockedSsrf to ARB
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            pluginText(
              context,
              en: 'Blocked unsafe or private-network stream URL.',
              zhHans: '已拦截不安全或内网播放地址。',
              zhHant: '已攔截不安全或內網播放位址。',
              ja: '安全でない、またはプライベートネットワークの再生 URL をブロックしました。',
            ),
          ),
        ),
      );
    }
  }
}
