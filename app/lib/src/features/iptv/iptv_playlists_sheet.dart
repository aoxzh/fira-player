// Clean IPTV Playlist Management Sheet & Multi-Line Channel Picker Sheet (GAP-09).
//
// Strictly follows `design/UI_DESIGN_SPEC.md`:
// - Zero raw hex colors (tokens.dart exclusively)
// - Zero nested glass surfaces (`FiraAdaptiveSheet` + `FiraSurfaceCard`)
// - Max 2 badges per card
// - Clean 4-locale switch helper (en / zh-Hans / zh-Hant / ja)

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'iptv_service.dart';

String iptvLocalizedText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  return switch (locale.languageCode) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };
}

/// Formats compact multi-line badge label (`2 lines` / `2 线路` / `2 回線`).
String formatIptvLinesBadge(Locale locale, int count) => iptvLocalizedText(
  locale,
  en: '$count lines',
  zhHans: '$count 线路',
  zhHant: '$count 線路',
  ja: '$count 回線',
);

/// Formats an in-player route label (`Line 1 · Playlist` / `线路 1 · Playlist`).
String formatIptvLineRouteLabel(
  Locale locale,
  int index,
  String? playlistName,
) {
  final prefix = iptvLocalizedText(
    locale,
    en: 'Line ${index + 1}',
    zhHans: '线路 ${index + 1}',
    zhHant: '線路 ${index + 1}',
    ja: '回線 ${index + 1}',
  );
  final cleanName = playlistName?.trim() ?? '';
  return cleanName.isEmpty ? prefix : '$prefix · $cleanName';
}

/// Opens the IPTV playlist management sheet (replaces the old InputChip bar on IptvPage).
Future<void> showIptvPlaylistsSheet({
  required BuildContext context,
  required VoidCallback onImportPlaylist,
  required Future<void> Function() onRefreshEpg,
}) {
  final locale = Localizations.localeOf(context);
  final title = iptvLocalizedText(
    locale,
    en: 'Manage Playlists',
    zhHans: '管理订阅源',
    zhHant: '管理訂閱源',
    ja: 'プレイリスト管理',
  );
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: title,
    builder: (ctx) => _IptvPlaylistsSheetBody(
      onImportPlaylist: () {
        Navigator.of(ctx).pop();
        onImportPlaylist();
      },
      onRefreshEpg: onRefreshEpg,
    ),
  );
}

class _IptvPlaylistsSheetBody extends ConsumerStatefulWidget {
  const _IptvPlaylistsSheetBody({
    required this.onImportPlaylist,
    required this.onRefreshEpg,
  });

  final VoidCallback onImportPlaylist;
  final Future<void> Function() onRefreshEpg;

  @override
  ConsumerState<_IptvPlaylistsSheetBody> createState() =>
      _IptvPlaylistsSheetBodyState();
}

class _IptvPlaylistsSheetBodyState
    extends ConsumerState<_IptvPlaylistsSheetBody> {
  String? _refreshingPlaylistId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final state = ref.watch(iptvStateProvider);

    final refreshTooltip = iptvLocalizedText(
      locale,
      en: 'Refresh playlist',
      zhHans: '刷新订阅',
      zhHant: '重新整理訂閱',
      ja: '更新',
    );
    final localLabel = iptvLocalizedText(
      locale,
      en: 'Local / Pasted',
      zhHans: '本地 / 粘贴',
      zhHant: '本機 / 貼上',
      ja: 'ローカル',
    );
    final epgReadyLabel = iptvLocalizedText(
      locale,
      en: 'EPG linked',
      zhHans: '已配置 EPG',
      zhHant: '已配置 EPG',
      ja: 'EPG 設定済み',
    );
    final noEpgLabel = iptvLocalizedText(
      locale,
      en: 'No EPG URL',
      zhHans: '未配置 EPG',
      zhHant: '未配置 EPG',
      ja: 'EPG 未設定',
    );

    return SingleChildScrollView(
      key: const Key('iptv_playlists_sheet'),
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.lg,
        FiraSpacing.sm,
        FiraSpacing.lg,
        FiraSpacing.xl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < state.playlists.length; i++) ...[
            if (i > 0) const SizedBox(height: FiraSpacing.sm),
            Builder(
              builder: (_) {
                final playlist = state.playlists[i];
                final hasUrl =
                    playlist.sourceUrl != null &&
                    isValidIptvHttpUrl(playlist.sourceUrl!);
                final hasEpg =
                    playlist.epgUrl != null &&
                    isValidIptvHttpUrl(playlist.epgUrl!);
                final host = hasUrl
                    ? (Uri.tryParse(playlist.sourceUrl!)?.host ??
                          playlist.sourceUrl!)
                    : localLabel;
                final refreshing = _refreshingPlaylistId == playlist.id;

                return FiraSurfaceCard(
                  key: Key('iptv_playlist_row_${playlist.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.sm + 2,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.playlist_play_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: FiraSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    playlist.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: FiraSpacing.xs),
                                FiraMetaTag(
                                  label: l10n.iptvChannelsCount(
                                    playlist.channels.length,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '$host · ${hasEpg ? epgReadyLabel : noEpgLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hasUrl)
                        IconButton(
                          key: Key('iptv_playlist_refresh_${playlist.id}'),
                          tooltip: refreshTooltip,
                          onPressed: refreshing
                              ? null
                              : () async {
                                  setState(
                                    () => _refreshingPlaylistId = playlist.id,
                                  );
                                  try {
                                    await ref
                                        .read(iptvStateProvider.notifier)
                                        .refreshPlaylist(playlist.id);
                                  } catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.maybeOf(
                                        context,
                                      )?.showSnackBar(
                                        SnackBar(content: Text('$e')),
                                      );
                                    }
                                  } finally {
                                    if (mounted) {
                                      setState(
                                        () => _refreshingPlaylistId = null,
                                      );
                                    }
                                  }
                                },
                          icon: refreshing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded, size: 18),
                        ),
                      IconButton(
                        key: Key('iptv_playlist_delete_${playlist.id}'),
                        tooltip: l10n.iptvDeletePlaylist,
                        onPressed: () async {
                          await ref
                              .read(iptvStateProvider.notifier)
                              .deletePlaylist(playlist.id);
                          if (context.mounted &&
                              ref.read(iptvStateProvider).playlists.isEmpty) {
                            Navigator.of(context).pop();
                          }
                        },
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: colors.danger,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
          const SizedBox(height: FiraSpacing.lg),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('iptv_sheet_refresh_epg_btn'),
                  onPressed: state.isRefreshingEpg
                      ? null
                      : () async {
                          await widget.onRefreshEpg();
                        },
                  icon: const Icon(Icons.schedule_rounded, size: 17),
                  label: Text(l10n.iptvRefreshEpg),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: FilledButton.icon(
                  key: const Key('iptv_sheet_import_btn'),
                  onPressed: widget.onImportPlaylist,
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: Text(l10n.iptvImportCta),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens a clean line picker sheet for multi-line IPTV channels (GAP-09).
Future<void> showIptvChannelLinesSheet({
  required BuildContext context,
  required IptvGroupedChannel grouped,
  required Map<String, String> playlistNamesById,
  required ValueChanged<int> onSelectLineIndex,
}) {
  final locale = Localizations.localeOf(context);
  final titlePrefix = iptvLocalizedText(
    locale,
    en: 'Switch Line',
    zhHans: '选择直播线路',
    zhHant: '選擇直播線路',
    ja: '回線を選択',
  );
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: '$titlePrefix · ${grouped.primary.name}',
    builder: (ctx) {
      final colors = ctx.firaColors;
      final textTheme = Theme.of(ctx).textTheme;
      return SingleChildScrollView(
        key: const Key('iptv_channel_lines_sheet'),
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.sm,
          FiraSpacing.lg,
          FiraSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < grouped.lines.length; i++) ...[
              if (i > 0) const SizedBox(height: FiraSpacing.sm),
              Builder(
                builder: (_) {
                  final line = grouped.lines[i];
                  final playlistName = playlistNamesById[line.playlistId];
                  final host = Uri.tryParse(line.streamUrl)?.host ?? '';
                  final formatTag =
                      line.streamUrl.toLowerCase().contains('.m3u8')
                      ? 'HLS'
                      : 'TS';
                  return FiraSurfaceCard(
                    key: Key('iptv_line_option_$i'),
                    selected: i == 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: FiraSpacing.sm + 2,
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onSelectLineIndex(i);
                    },
                    child: Row(
                      children: [
                        Icon(
                          Icons.live_tv_rounded,
                          size: 20,
                          color: i == 0
                              ? colors.accent
                              : colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: FiraSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      formatIptvLineRouteLabel(
                                        locale,
                                        i,
                                        playlistName,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: FiraSpacing.xs),
                                  FiraMetaTag(label: formatTag),
                                ],
                              ),
                              if (host.isNotEmpty || line.name != grouped.primary.name) ...[
                                const SizedBox(height: 3),
                                Text(
                                  [
                                    if (line.name != grouped.primary.name)
                                      line.name,
                                    if (host.isNotEmpty) host,
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Icon(
                          Icons.play_arrow_rounded,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      );
    },
  );
}
