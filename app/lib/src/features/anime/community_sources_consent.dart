// Opt-in third-party community source consent, disclaimer dialog, and external
// index sync helpers (Default OFF, hidden on App Store builds).
//
// Compliance: Fira Player does NOT host, operate, or maintain any third-party
// rules or live TV streams; external community repositories are fetched only
// after explicit user consent. All colors come exclusively from tokens.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../iptv/iptv_service.dart';
import 'kazumi_rule_service.dart';

/// External community Kazumi rule repository index (maintained externally on GitHub).
const String kCommunityKazumiRulesIndexUrl =
    'https://raw.githubusercontent.com/Predidit/KazumiRules/main/index.json';

/// External community `iptv-org` public Chinese FTA playlist (maintained externally).
const String kCommunityIptvChineseFtaUrl =
    'https://iptv-org.github.io/iptv/languages/zho.m3u';

/// External community `iptv-org` public Global FTA playlist (maintained externally).
const String kCommunityIptvGlobalFtaUrl =
    'https://iptv-org.github.io/iptv/index.m3u';

/// Compile-time flag hiding community rule/IPTV prompts in App Store builds.
const bool kFiraIsAppStoreBuild = bool.fromEnvironment(
  'FIRA_APP_STORE',
  defaultValue: false,
);

/// Domain triggering the community source consent/sync dialog.
enum CommunitySourceDomain { anime, iptv }

/// Selectable public FTA IPTV index region.
enum CommunityIptvRegion {
  chineseFta,
  globalFta;

  String get url => switch (this) {
    CommunityIptvRegion.chineseFta => kCommunityIptvChineseFtaUrl,
    CommunityIptvRegion.globalFta => kCommunityIptvGlobalFtaUrl,
  };

  String get playlistName => switch (this) {
    CommunityIptvRegion.chineseFta => 'Community Chinese FTA (iptv-org)',
    CommunityIptvRegion.globalFta => 'Community Global FTA (iptv-org)',
  };

  static CommunityIptvRegion fromString(String? raw) => raw == 'globalFta'
      ? CommunityIptvRegion.globalFta
      : CommunityIptvRegion.chineseFta;
}

/// Persisted user preference state for opt-in third-party community sources.
@immutable
class CommunitySourcesState {
  const CommunitySourcesState({
    this.hasPrompted = false,
    this.enabled = false,
    this.animePrompted = false,
    this.iptvPrompted = false,
    this.iptvRegion = CommunityIptvRegion.chineseFta,
    this.hydrated = false,
    this.syncing = false,
    this.syncCompleted = 0,
    this.syncTotal = 0,
    this.customKazumiRepoUrl = '',
  });

  final bool hasPrompted;
  final bool enabled;
  final bool animePrompted;
  final bool iptvPrompted;
  final CommunityIptvRegion iptvRegion;
  final bool hydrated;
  final bool syncing;
  final int syncCompleted;
  final int syncTotal;
  final String customKazumiRepoUrl;

  bool hasPromptedFor(CommunitySourceDomain domain) => switch (domain) {
    CommunitySourceDomain.anime => hasPrompted || animePrompted,
    CommunitySourceDomain.iptv => hasPrompted || iptvPrompted,
  };

  CommunitySourcesState copyWith({
    bool? hasPrompted,
    bool? enabled,
    bool? animePrompted,
    bool? iptvPrompted,
    CommunityIptvRegion? iptvRegion,
    bool? hydrated,
    bool? syncing,
    int? syncCompleted,
    int? syncTotal,
    String? customKazumiRepoUrl,
  }) => CommunitySourcesState(
    hasPrompted: hasPrompted ?? this.hasPrompted,
    enabled: enabled ?? this.enabled,
    animePrompted: animePrompted ?? this.animePrompted,
    iptvPrompted: iptvPrompted ?? this.iptvPrompted,
    iptvRegion: iptvRegion ?? this.iptvRegion,
    hydrated: hydrated ?? this.hydrated,
    syncing: syncing ?? this.syncing,
    syncCompleted: syncCompleted ?? this.syncCompleted,
    syncTotal: syncTotal ?? this.syncTotal,
    customKazumiRepoUrl: customKazumiRepoUrl ?? this.customKazumiRepoUrl,
  );

  Map<String, dynamic> toJson() => {
    'hasPrompted': hasPrompted,
    'enabled': enabled,
    'animePrompted': animePrompted,
    'iptvPrompted': iptvPrompted,
    'iptvRegion': iptvRegion.name,
    if (customKazumiRepoUrl.isNotEmpty)
      'customKazumiRepoUrl': customKazumiRepoUrl,
  };

  factory CommunitySourcesState.fromJson(Map<String, dynamic> json) =>
      CommunitySourcesState(
        hasPrompted: json['hasPrompted'] == true,
        enabled: json['enabled'] == true,
        animePrompted: json['animePrompted'] == true,
        iptvPrompted: json['iptvPrompted'] == true,
        iptvRegion: CommunityIptvRegion.fromString(
          json['iptvRegion']?.toString(),
        ),
        customKazumiRepoUrl: json['customKazumiRepoUrl']?.toString().trim() ?? '',
        hydrated: true,
      );
}

/// Atomic local JSON store under `<appSupportDir>/fira_community_sources.json`.
class CommunitySourcesStore {
  const CommunitySourcesStore({this.overrideDir, this.memoryOnly = false});

  final Directory? overrideDir;
  final bool memoryOnly;

  Future<File?> _file() async {
    if (memoryOnly) return null;
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      if (!root.existsSync()) root.createSync(recursive: true);
      return File(
        '${root.path}${Platform.pathSeparator}fira_community_sources.json',
      );
    } catch (_) {
      return null;
    }
  }

  Future<CommunitySourcesState> load() async {
    try {
      final f = await _file();
      if (f == null || !f.existsSync()) {
        return const CommunitySourcesState(hydrated: true);
      }
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! Map<String, dynamic>) {
        return const CommunitySourcesState(hydrated: true);
      }
      return CommunitySourcesState.fromJson(decoded);
    } catch (_) {
      return const CommunitySourcesState(hydrated: true);
    }
  }

  Future<void> save(CommunitySourcesState state) async {
    try {
      final f = await _file();
      if (f == null) return;
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(state.toJson()), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
  }
}

final communitySourcesStoreProvider = Provider<CommunitySourcesStore>(
  (_) => const CommunitySourcesStore(),
);

final communityAppStoreChannelProvider = Provider<bool>(
  (_) => kFiraIsAppStoreBuild,
);

/// Overridable community index URLs for clean offline testing.
final communityKazumiIndexUrlProvider = Provider<String>(
  (_) => kCommunityKazumiRulesIndexUrl,
);

final communityIptvUrlBuilderProvider =
    Provider<String Function(CommunityIptvRegion)>(
      (_) => (region) => region.url,
    );

class CommunitySourcesNotifier extends Notifier<CommunitySourcesState> {
  @override
  CommunitySourcesState build() {
    unawaited(_hydrate());
    return const CommunitySourcesState();
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(communitySourcesStoreProvider).load();
    if (!state.hydrated) {
      state = loaded;
    }
  }

  Future<void> declineConsent({CommunitySourceDomain? domain}) async {
    final next = state.copyWith(
      hasPrompted: true,
      enabled: false,
      animePrompted:
          domain == CommunitySourceDomain.anime ? true : state.animePrompted,
      iptvPrompted:
          domain == CommunitySourceDomain.iptv ? true : state.iptvPrompted,
      hydrated: true,
    );
    state = next;
    await ref.read(communitySourcesStoreProvider).save(next);
  }

  Future<void> acceptConsent({
    CommunityIptvRegion? region,
    CommunitySourceDomain? domain,
  }) async {
    final next = state.copyWith(
      hasPrompted: true,
      enabled: true,
      animePrompted:
          domain == CommunitySourceDomain.anime ? true : state.animePrompted,
      iptvPrompted:
          domain == CommunitySourceDomain.iptv ? true : state.iptvPrompted,
      iptvRegion: region ?? state.iptvRegion,
      hydrated: true,
    );
    state = next;
    await ref.read(communitySourcesStoreProvider).save(next);
  }

  Future<void> setEnabled(bool enabled) async {
    final next = state.copyWith(
      hasPrompted: true,
      enabled: enabled,
      hydrated: true,
    );
    state = next;
    await ref.read(communitySourcesStoreProvider).save(next);
  }

  Future<void> setIptvRegion(CommunityIptvRegion region) async {
    final next = state.copyWith(iptvRegion: region, hydrated: true);
    state = next;
    await ref.read(communitySourcesStoreProvider).save(next);
  }

  Future<void> setCustomKazumiRepoUrl(String url) async {
    final trimmed = url.trim();
    final next = state.copyWith(customKazumiRepoUrl: trimmed, hydrated: true);
    state = next;
    await ref.read(communitySourcesStoreProvider).save(next);
  }

  Future<int> syncCommunityKazumiRules({
    KazumiSyncProgressCallback? onProgress,
    String? overrideRepoUrl,
  }) async {
    state = state.copyWith(syncing: true, syncCompleted: 0, syncTotal: 0);
    try {
      final candidate = (overrideRepoUrl ?? state.customKazumiRepoUrl).trim();
      final url = isValidKazumiHttpUrl(candidate)
          ? candidate
          : ref.read(communityKazumiIndexUrlProvider);
      return await ref.read(kazumiRulesProvider.notifier).importFromUrl(
        url,
        onProgress: (done, total) {
          state = state.copyWith(syncCompleted: done, syncTotal: total);
          onProgress?.call(done, total);
        },
      );
    } finally {
      state = state.copyWith(syncing: false);
    }
  }

  Future<int> syncCommunityIptvPlaylist({CommunityIptvRegion? region}) async {
    final targetRegion = region ?? state.iptvRegion;
    state = state.copyWith(syncing: true, iptvRegion: targetRegion);
    try {
      final urlBuilder = ref.read(communityIptvUrlBuilderProvider);
      final record = await ref.read(iptvStateProvider.notifier).importM3uUrl(
        name: targetRegion.playlistName,
        url: urlBuilder(targetRegion),
      );
      return record.channels.length;
    } finally {
      state = state.copyWith(syncing: false);
    }
  }
}

final communitySourcesProvider =
    NotifierProvider<CommunitySourcesNotifier, CommunitySourcesState>(
      CommunitySourcesNotifier.new,
    );

/// Displays the first-run / opt-in Third-Party Community Sources & Disclaimer
/// dialog and, upon explicit agreement, syncs the chosen external index.
Future<bool?> showCommunitySourcesConsentDialog(
  BuildContext context,
  WidgetRef ref, {
  required CommunitySourceDomain domain,
}) async {
  if (ref.read(communityAppStoreChannelProvider)) return false;

  final l10n = AppLocalizations.of(context);
  final colors = context.firaColors;
  var selectedRegion = ref.read(communitySourcesProvider).iptvRegion;
  var syncing = false;
  var syncDone = 0;
  var syncTotal = 0;
  String? errorText;

  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        final targetUrl = domain == CommunitySourceDomain.anime
            ? ref.read(communityKazumiIndexUrlProvider)
            : ref.read(communityIptvUrlBuilderProvider)(selectedRegion);

        return AlertDialog(
          title: Row(
            children: [
              Icon(Icons.public_rounded, color: colors.flameGold),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(child: Text(l10n.communitySourcesTitle)),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant,
                      borderRadius: BorderRadius.circular(FiraRadius.md),
                      border: Border.all(color: colors.outline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.shield_outlined,
                              size: 16,
                              color: colors.flameGold,
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Text(
                              l10n.communitySourcesDisclaimerTitle,
                              style: Theme.of(ctx).textTheme.labelLarge
                                  ?.copyWith(
                                    color: colors.flameGold,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: FiraSpacing.xs),
                        Text(
                          l10n.communitySourcesDisclaimerBody,
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (domain == CommunitySourceDomain.iptv) ...[
                    const SizedBox(height: FiraSpacing.md),
                    Wrap(
                      spacing: FiraSpacing.sm,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        ChoiceChip(
                          label: Text(l10n.communitySourcesIptvChinese),
                          selected:
                              selectedRegion == CommunityIptvRegion.chineseFta,
                          onSelected: syncing
                              ? null
                              : (_) => setDialogState(
                                  () => selectedRegion =
                                      CommunityIptvRegion.chineseFta,
                                ),
                        ),
                        ChoiceChip(
                          label: Text(l10n.communitySourcesIptvGlobal),
                          selected:
                              selectedRegion == CommunityIptvRegion.globalFta,
                          onSelected: syncing
                              ? null
                              : (_) => setDialogState(
                                  () => selectedRegion =
                                      CommunityIptvRegion.globalFta,
                                ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: FiraSpacing.md),
                  SelectableText(
                    targetUrl,
                    style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (syncing) ...[
                    const SizedBox(height: FiraSpacing.md),
                    LinearProgressIndicator(
                      value: syncTotal > 0
                          ? (syncDone / syncTotal).clamp(0.0, 1.0)
                          : null,
                    ),
                    if (syncTotal > 0) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        Localizations.localeOf(
                          ctx,
                        ).languageCode.startsWith('zh')
                            ? '正在同步规则 $syncDone/$syncTotal...'
                            : 'Syncing rules $syncDone/$syncTotal...',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                  if (errorText != null) ...[
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      errorText!,
                      style: Theme.of(
                        ctx,
                      ).textTheme.bodySmall?.copyWith(color: colors.danger),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: syncing
                  ? null
                  : () async {
                      await ref
                          .read(communitySourcesProvider.notifier)
                          .declineConsent(domain: domain);
                      if (ctx.mounted) Navigator.of(ctx).pop(false);
                    },
              child: Text(l10n.communitySourcesKeepOff),
            ),
            FilledButton.icon(
              onPressed: syncing
                  ? null
                  : () async {
                      setDialogState(() {
                        syncing = true;
                        syncDone = 0;
                        syncTotal = 0;
                        errorText = null;
                      });
                      try {
                        final notifier = ref.read(
                          communitySourcesProvider.notifier,
                        );
                        await notifier.acceptConsent(
                          region: selectedRegion,
                          domain: domain,
                        );
                        final count = domain == CommunitySourceDomain.anime
                            ? await notifier.syncCommunityKazumiRules(
                                onProgress: (done, total) {
                                  if (ctx.mounted) {
                                    setDialogState(() {
                                      syncDone = done;
                                      syncTotal = total;
                                    });
                                  }
                                },
                              )
                            : await notifier.syncCommunityIptvPlaylist(
                                region: selectedRegion,
                              );
                        if (ctx.mounted) {
                          Navigator.of(ctx).pop(true);
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            SnackBar(
                              content: Text(
                                l10n.communitySourcesSyncSuccess(count),
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          syncing = false;
                          errorText = '$e';
                        });
                      }
                    },
              icon: const Icon(Icons.cloud_download_rounded, size: 18),
              label: Text(l10n.communitySourcesAgreeEnable),
            ),
          ],
        );
      },
    ),
  );
}
