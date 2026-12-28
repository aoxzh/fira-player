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
      final l10n = Localizations.of<AppLocalizations>(
        context,
        AppLocalizations,
      );
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            l10n?.lanPushKidsBlocked ??
                'LAN phone push is disabled in Kids Mode.',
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
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n?.lanPushInvalidStreamScheme ??
                    'Rejected invalid stream URL scheme.',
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
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n?.lanPushIptvImported ??
                    'IPTV playlist imported from phone.',
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          final err = _sanitizeRouterError(e);
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n?.lanPushIptvFailed(err) ?? 'IPTV import failed: $err',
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
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n?.lanPushIptvImported ??
                    'IPTV playlist imported from phone.',
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          final err = _sanitizeRouterError(e);
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n?.lanPushIptvFailed(err) ?? 'IPTV import failed: $err',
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
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n?.lanPushSubtitleSaved(safeName) ??
                    'Subtitle saved: $safeName',
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          final err = _sanitizeRouterError(e);
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n?.lanPushSubtitleFailed(err) ??
                    'Subtitle save failed: $err',
              ),
            ),
          );
        }
      }

    case 'server_url':
      await Clipboard.setData(ClipboardData(text: value));
      if (context.mounted) {
        final l10n = Localizations.of<AppLocalizations>(
          context,
          AppLocalizations,
        );
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              l10n?.lanPushServerUrlCopied ??
                  'Server URL copied. Paste it in Sources to connect.',
            ),
          ),
        );
      }

    case 'tmdb_key':
      try {
        await ref.read(firaCoreProvider).setTmdbApiKey(value);
        if (context.mounted) {
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          messenger?.showSnackBar(
            SnackBar(
              content: Text(l10n?.lanPushTmdbSaved ?? 'TMDB API key saved.'),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          final l10n = Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          );
          final err = _sanitizeRouterError(e);
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n?.lanPushTmdbFailed(err) ??
                    'Failed to save TMDB key: $err',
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
