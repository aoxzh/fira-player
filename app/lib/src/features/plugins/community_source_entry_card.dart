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
          trailing: const CommunityUnofficialBadge(compact: true),
          onTap: () => unawaited(
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CommunitySourceBrowserPage(
                  isKidsMode: isKids,
                  onPlayStream: ({
                    required String title,
                    required String url,
                    required String sourceName,
                  }) {
                    final target = FiraPlaybackTarget(
                      itemId: 0,
                      itemUid: 'community:${url.hashCode}',
                      title: title,
                      subtitle: sourceName,
                      uri: url,
                      viaProxy: false,
                      container: url.toLowerCase().contains('.m3u8')
                          ? 'hls'
                          : 'mp4',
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
                        onPayloadReceived: (payload) {
                          if (dialogCtx.mounted &&
                              payload.value.trim().isNotEmpty) {
                            Navigator.of(dialogCtx).pop(payload.value.trim());
                          }
                        },
                      ),
                    );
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
