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
import '../../l10n/generated/app_localizations.dart';
import '../anime/community_sources_consent.dart' show kFiraIsAppStoreBuild;
import '../iptv/iptv_service.dart' show iptvStateProvider;
import '../player/video_player_page.dart';
import '../settings/settings_card_primitives.dart';
import 'lan_push_qr_dialog.dart';

/// Routes a validated [LanPushPayload] received from a phone browser.
///
/// Enforces strict URL scheme validation and gates `iptv_url` / `iptv_text`
/// behind `!kFiraIsAppStoreBuild`.
Future<void> routeLanPushPayload(
  BuildContext context,
  WidgetRef ref,
  LanPushPayload payload,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final value = payload.value.trim();
  if (value.isEmpty) return;

  switch (payload.kind) {
    case 'stream_url':
      final uri = Uri.tryParse(value);
      final scheme = uri?.scheme.toLowerCase() ?? '';
      const allowed = {'http', 'https', 'rtsp', 'rtmp', 'rtmps', 'rtp', 'udp'};
      if (uri == null || !allowed.contains(scheme)) {
        messenger?.showSnackBar(
          const SnackBar(content: Text('Rejected invalid stream URL scheme.')),
        );
        return;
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
      if (kFiraIsAppStoreBuild) return;
      try {
        await ref
            .read(iptvStateProvider.notifier)
            .importM3uUrl(
              name: payload.fileName?.trim().isNotEmpty == true
                  ? payload.fileName!.trim()
                  : 'LAN IPTV',
              url: value,
            );
        messenger?.showSnackBar(
          const SnackBar(content: Text('IPTV playlist imported from phone.')),
        );
      } catch (e) {
        messenger?.showSnackBar(
          SnackBar(content: Text('IPTV import failed: $e')),
        );
      }

    case 'iptv_text':
      if (kFiraIsAppStoreBuild) return;
      try {
        await ref
            .read(iptvStateProvider.notifier)
            .importM3uText(
              name: payload.fileName?.trim().isNotEmpty == true
                  ? payload.fileName!.trim()
                  : 'LAN IPTV',
              content: value,
            );
        messenger?.showSnackBar(
          const SnackBar(content: Text('IPTV playlist imported from phone.')),
        );
      } catch (e) {
        messenger?.showSnackBar(
          SnackBar(content: Text('IPTV import failed: $e')),
        );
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
        messenger?.showSnackBar(
          SnackBar(content: Text('Subtitle saved: $safeName')),
        );
      } catch (e) {
        messenger?.showSnackBar(
          SnackBar(content: Text('Subtitle save failed: $e')),
        );
      }

    case 'server_url':
      await Clipboard.setData(ClipboardData(text: value));
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Server URL copied. Paste it in Sources to connect.'),
        ),
      );

    case 'tmdb_key':
      try {
        await ref.read(firaCoreProvider).setTmdbApiKey(value);
        messenger?.showSnackBar(
          const SnackBar(content: Text('TMDB API key saved.')),
        );
      } catch (e) {
        messenger?.showSnackBar(
          SnackBar(content: Text('Failed to save TMDB key: $e')),
        );
      }
  }
}

/// Compact Settings entry card launching [showLanPushQrDialog].
class LanPushSettingsEntryCard extends ConsumerWidget {
  const LanPushSettingsEntryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
          showLanPushQrDialog(
            context,
            core: ref.read(firaCoreProvider),
            onPayloadReceived: (payload) =>
                unawaited(routeLanPushPayload(context, ref, payload)),
          ),
        ),
      ),
    );
  }
}
