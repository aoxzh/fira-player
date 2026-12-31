// SemVer plugin update checker sheet comparing installed plugins against the
// built-in first-party gallery (`pluginGalleryForChannel`) plus optional custom
// HTTPS catalog URLs.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_plugin_rpc_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../settings/app_updater.dart' show compareSemVer;

export '../settings/app_updater.dart' show compareSemVer;

/// Entry parsed from an external HTTPS plugin catalog JSON file.
@immutable
class PluginCatalogEntry {
  const PluginCatalogEntry({
    required this.id,
    required this.name,
    required this.version,
    this.downloadUrl,
    this.changelog,
    this.verified = false,
  });

  final String id;
  final String name;
  final String version;
  final String? downloadUrl;
  final String? changelog;
  final bool verified;

  factory PluginCatalogEntry.fromJson(Map<String, dynamic> json) =>
      PluginCatalogEntry(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? json['id']?.toString() ?? '',
        version: json['version']?.toString() ?? '0.0.0',
        downloadUrl:
            json['downloadUrl']?.toString() ?? json['download_url']?.toString(),
        changelog: json['changelog']?.toString(),
        verified: json['verified'] == true,
      );
}

/// Computed upgrade candidate comparing an installed plugin to a catalog item.
@immutable
class PluginUpdateCandidate {
  const PluginUpdateCandidate({
    required this.id,
    required this.name,
    required this.installedVersion,
    required this.latestVersion,
    required this.sourceLabel,
    required this.verified,
    required this.isBuiltinGallery,
    this.downloadUrl,
    this.changelog,
  });

  final String id;
  final String name;
  final String installedVersion;
  final String latestVersion;
  final String sourceLabel;
  final bool verified;
  final bool isBuiltinGallery;
  final String? downloadUrl;
  final String? changelog;
}

/// Maximum accepted external plugin catalog payload size (2 MiB).
const int kMaxPluginCatalogBytes = 2 * 1024 * 1024;

bool _isBlockedIpv4Bytes(List<int> b) {
  if (b.length != 4) return true;
  final a = b[0];
  final c = b[1];
  return a == 0 || // 0.0.0.0/8 (unspecified)
      a == 10 || // 10.0.0.0/8 (RFC1918)
      a == 127 || // 127.0.0.0/8 (loopback)
      (a == 100 && c >= 64 && c <= 127) || // 100.64.0.0/10 (CGNAT)
      (a == 169 && c == 254) || // 169.254.0.0/16 (link-local / cloud metadata)
      (a == 172 && c >= 16 && c <= 31) || // 172.16.0.0/12 (RFC1918)
      (a == 192 && c == 168) || // 192.168.0.0/16 (RFC1918)
      a >= 224; // multicast / reserved
}

/// Returns `true` if [address] targets loopback, private, link-local,
/// metadata, unspecified, CGNAT, ULA, or multicast space.
bool isBlockedCatalogAddress(InternetAddress address) {
  final raw = address.rawAddress;
  if (address.type == InternetAddressType.IPv4 || raw.length == 4) {
    return _isBlockedIpv4Bytes(raw);
  }
  if (raw.length != 16) return true;
  // All zeros (`::`) or loopback (`::1`)
  var nonZero = false;
  for (var i = 0; i < 15; i++) {
    if (raw[i] != 0) {
      nonZero = true;
      break;
    }
  }
  if (!nonZero && (raw[15] == 0 || raw[15] == 1)) return true;
  // IPv4-mapped IPv6 (`::ffff:a.b.c.d`)
  final isV4Mapped =
      raw[0] == 0 &&
      raw[1] == 0 &&
      raw[2] == 0 &&
      raw[3] == 0 &&
      raw[4] == 0 &&
      raw[5] == 0 &&
      raw[6] == 0 &&
      raw[7] == 0 &&
      raw[8] == 0 &&
      raw[9] == 0 &&
      raw[10] == 0xFF &&
      raw[11] == 0xFF;
  if (isV4Mapped) {
    return _isBlockedIpv4Bytes(raw.sublist(12, 16));
  }
  // Unique Local Addresses (`fc00::/7`)
  if ((raw[0] & 0xFE) == 0xFC) return true;
  // Link-local (`fe80::/10`)
  if (raw[0] == 0xFE && (raw[1] & 0xC0) == 0x80) return true;
  // Multicast (`ff00::/8`)
  if (raw[0] == 0xFF) return true;
  return false;
}

bool _isObfuscatedNumericIpv4(String host) {
  // Single integer (e.g. 2130706433) or hex integer (e.g. 0x7f000001)
  if (RegExp(r'^(?:0[xX][0-9a-fA-F]+|\d+)$').hasMatch(host)) return true;
  final parts = host.split('.');
  if (parts.length >= 2 && parts.length <= 4) {
    final allNumeric = parts.every(
      (p) => RegExp(r'^(?:0[xX][0-9a-fA-F]+|\d+)$').hasMatch(p),
    );
    if (allNumeric) {
      // Octal (leading zero on multi-digit part), hex, or short dotted forms.
      if (parts.length != 4) return true;
      for (final p in parts) {
        if (p.startsWith('0x') || p.startsWith('0X')) return true;
        if (p.length > 1 && p.startsWith('0')) return true;
      }
    }
  }
  return false;
}

/// Validates a custom catalog URL: strictly requires `https://`, no userinfo,
/// and blocks loopback, private LAN, link-local, metadata, and obfuscated hosts.
Uri? parseHttpsCatalogUri(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.scheme.toLowerCase() != 'https') return null;
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  var host = uri.host.toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  while (host.endsWith('.')) {
    host = host.substring(0, host.length - 1);
  }
  if (host.isEmpty) return null;
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host == 'metadata.google.internal' ||
      host == 'metadata.goog') {
    return null;
  }
  if (_isObfuscatedNumericIpv4(host)) return null;
  final literal = InternetAddress.tryParse(host);
  if (literal != null && isBlockedCatalogAddress(literal)) return null;
  return uri;
}

/// Parses either a top-level JSON array or `{"plugins": [...]}` catalog body.
List<PluginCatalogEntry> parsePluginCatalogJson(String body) {
  final decoded = jsonDecode(body);
  final List<dynamic>? list = switch (decoded) {
    final List<dynamic> l => l,
    final Map<dynamic, dynamic> m when m['plugins'] is List =>
      m['plugins'] as List<dynamic>,
    _ => null,
  };
  if (list == null) return const [];
  return [
    for (final item in list)
      if (item is Map<String, dynamic> &&
          (item['id']?.toString().trim().isNotEmpty ?? false))
        PluginCatalogEntry.fromJson(item),
  ];
}

/// Computes available plugin upgrades using SemVer comparison.
List<PluginUpdateCandidate> diffPluginUpdates({
  required List<FiraPluginInfo> installed,
  required List<FiraPluginGalleryItem> gallery,
  List<PluginCatalogEntry> externalEntries = const [],
}) {
  final installedById = <String, FiraPluginInfo>{
    for (final p in installed) p.id: p,
  };
  final bestById = <String, PluginUpdateCandidate>{};

  void consider(PluginUpdateCandidate candidate) {
    final current = installedById[candidate.id];
    if (current == null) return;
    if (compareSemVer(candidate.latestVersion, current.version) <= 0) return;
    final prev = bestById[candidate.id];
    if (prev == null ||
        compareSemVer(candidate.latestVersion, prev.latestVersion) > 0) {
      bestById[candidate.id] = candidate;
    }
  }

  for (final g in gallery) {
    final current = installedById[g.id];
    if (current == null) continue;
    consider(
      PluginUpdateCandidate(
        id: g.id,
        name: g.name.isNotEmpty ? g.name : current.name,
        installedVersion: current.version,
        latestVersion: g.version,
        sourceLabel: 'Official Gallery',
        verified: true,
        isBuiltinGallery: true,
      ),
    );
  }

  for (final e in externalEntries) {
    final current = installedById[e.id];
    if (current == null) continue;
    consider(
      PluginUpdateCandidate(
        id: e.id,
        name: e.name.isNotEmpty ? e.name : current.name,
        installedVersion: current.version,
        latestVersion: e.version,
        sourceLabel: 'HTTPS Catalog',
        verified: e.verified,
        isBuiltinGallery: false,
        downloadUrl: e.downloadUrl,
        changelog: e.changelog,
      ),
    );
  }

  final results = bestById.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return results;
}

/// Fetches a JSON plugin catalog from a validated public HTTPS URI.
///
/// Manually validates every redirect hop against SSRF rules and HTTPS scheme,
/// verifies DNS resolution does not return private/loopback/metadata IPs, and
/// caps response size at [maxBytes] (default 2 MiB).
Future<List<PluginCatalogEntry>> fetchExternalPluginCatalog(
  Uri uri, {
  HttpClient? httpClient,
  Future<List<InternetAddress>> Function(String host)? dnsLookup,
  int maxBytes = kMaxPluginCatalogBytes,
  int maxRedirects = 4,
}) async {
  var current = parseHttpsCatalogUri(uri.toString());
  if (current == null) {
    throw const FormatException(
      'Custom catalog URL must be a public HTTPS URL without credentials.',
    );
  }
  final lookup = dnsLookup ?? InternetAddress.lookup;
  final owned = httpClient == null;
  final client =
      httpClient ?? (HttpClient()..connectionTimeout = const Duration(seconds: 8));
  try {
    for (var hop = 0; hop <= maxRedirects; hop++) {
      var host = current!.host.toLowerCase();
      if (host.startsWith('[') && host.endsWith(']')) {
        host = host.substring(1, host.length - 1);
      }
      if (InternetAddress.tryParse(host) == null) {
        final resolved = await lookup(host).timeout(const Duration(seconds: 6));
        if (resolved.isEmpty) {
          throw FormatException('Could not resolve catalog host: $host');
        }
        for (final addr in resolved) {
          if (isBlockedCatalogAddress(addr)) {
            throw FormatException(
              'Blocked private or loopback catalog address for host: $host',
            );
          }
        }
      }

      final req = await client.getUrl(current);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 12));

      final status = resp.statusCode;
      if (status == 301 ||
          status == 302 ||
          status == 303 ||
          status == 307 ||
          status == 308) {
        await resp.drain<void>();
        if (hop >= maxRedirects) {
          throw const HttpException('Too many redirects fetching plugin catalog');
        }
        final location = resp.headers.value(HttpHeaders.locationHeader);
        if (location == null || location.trim().isEmpty) {
          throw HttpException('Redirect HTTP $status missing Location header');
        }
        final next = current.resolve(location.trim());
        final validatedNext = parseHttpsCatalogUri(next.toString());
        if (validatedNext == null) {
          throw const FormatException(
            'Redirect blocked: catalog target must remain a public HTTPS URL.',
          );
        }
        current = validatedNext;
        continue;
      }

      if (status < 200 || status >= 300) {
        await resp.drain<void>();
        throw HttpException('HTTP $status', uri: current);
      }
      if (resp.contentLength > maxBytes) {
        await resp.drain<void>();
        throw FormatException(
          'Plugin catalog exceeds maximum allowed size ($maxBytes bytes).',
        );
      }

      final builder = BytesBuilder(copy: false);
      var totalBytes = 0;
      await for (final chunk in resp.timeout(const Duration(seconds: 12))) {
        totalBytes += chunk.length;
        if (totalBytes > maxBytes) {
          throw FormatException(
            'Plugin catalog exceeds maximum allowed size ($maxBytes bytes).',
          );
        }
        builder.add(chunk);
      }
      final body = utf8.decode(builder.takeBytes());
      return parsePluginCatalogJson(body);
    }
    throw const HttpException('Too many redirects fetching plugin catalog');
  } finally {
    if (owned) client.close(force: true);
  }
}

/// Opens the SemVer plugin update checker modal.
Future<void> showFiraPluginUpdatesSheet(
  BuildContext context, {
  required String channel,
  List<String> initialCatalogUrls = const [],
  Future<void> Function(PluginUpdateCandidate update)? onUpdateOverride,
}) {
  final locale = Localizations.maybeLocaleOf(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: FiraLocaleText.resolve(
      locale,
      en: 'Plugin Updates',
      zhHans: '插件更新检查',
      zhHant: '外掛更新檢查',
      ja: 'プラグイン更新確認',
    ),
    subtitle: FiraLocaleText.resolve(
      locale,
      en: 'Compare installed versions against the built-in gallery and HTTPS catalogs.',
      zhHans: '对比已安装插件与官方画廊及自定义 HTTPS 目录的 SemVer 版本。',
      zhHant: '比對已安裝外掛與官方畫廊及自訂 HTTPS 目錄的 SemVer 版本。',
      ja: 'インストール済みプラグインと公式ギャラリー・HTTPS カタログを比較します。',
    ),
    maxDialogWidth: 620,
    preferSideSheetOnWide: false,
    builder: (_) => FiraPluginUpdatesSheetBody(
      channel: channel,
      initialCatalogUrls: initialCatalogUrls,
      onUpdateOverride: onUpdateOverride,
    ),
  );
}

/// Stateful body for [showFiraPluginUpdatesSheet].
class FiraPluginUpdatesSheetBody extends ConsumerStatefulWidget {
  const FiraPluginUpdatesSheetBody({
    super.key,
    required this.channel,
    this.initialCatalogUrls = const [],
    this.onUpdateOverride,
    this.externalCatalogLoader,
  });

  final String channel;
  final List<String> initialCatalogUrls;
  final Future<void> Function(PluginUpdateCandidate update)? onUpdateOverride;
  final Future<List<PluginCatalogEntry>> Function(Uri uri)?
  externalCatalogLoader;

  @override
  ConsumerState<FiraPluginUpdatesSheetBody> createState() =>
      _FiraPluginUpdatesSheetBodyState();
}

class _FiraPluginUpdatesSheetBodyState
    extends ConsumerState<FiraPluginUpdatesSheetBody> {
  final TextEditingController _catalogCtrl = TextEditingController();
  int _checkGen = 0;
  bool _loading = true;
  String? _updatingId;
  String? _error;
  String? _feedback;
  List<PluginUpdateCandidate> _updates = const [];

  @override
  void initState() {
    super.initState();
    if (widget.initialCatalogUrls.isNotEmpty) {
      _catalogCtrl.text = widget.initialCatalogUrls.first;
    }
    _check();
  }

  @override
  void dispose() {
    _catalogCtrl.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final gen = ++_checkGen;
    setState(() {
      _loading = true;
      _error = null;
      _feedback = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final installed = await core.pluginList();
      if (!mounted || gen != _checkGen) return;
      final gallery = await core.pluginGalleryForChannel(widget.channel);
      if (!mounted || gen != _checkGen) return;
      final externalEntries = <PluginCatalogEntry>[];

      final rawUrl = _catalogCtrl.text.trim();
      if (rawUrl.isNotEmpty) {
        final uri = parseHttpsCatalogUri(rawUrl);
        if (uri == null) {
          throw const FormatException(
            'Custom catalog URL must be a public HTTPS URL without credentials.',
          );
        }
        final loader = widget.externalCatalogLoader ?? fetchExternalPluginCatalog;
        final loaded = await loader(uri);
        if (!mounted || gen != _checkGen) return;
        externalEntries.addAll(loaded);
      }

      final found = diffPluginUpdates(
        installed: installed,
        gallery: gallery,
        externalEntries: externalEntries,
      );
      if (!mounted || gen != _checkGen) return;
      setState(() {
        _updates = found;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _checkGen) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _applyUpdate(PluginUpdateCandidate update) async {
    if (_updatingId != null) return;
    setState(() {
      _updatingId = update.id;
      _feedback = null;
      _error = null;
    });
    try {
      if (widget.onUpdateOverride != null) {
        await widget.onUpdateOverride!(update);
      } else if (update.isBuiltinGallery) {
        await ref
            .read(firaCoreProvider)
            .pluginInstallBuiltin(update.id, channel: widget.channel);
        ref.invalidate(pluginsProvider);
        ref.invalidate(channelPluginsProvider(widget.channel));
        ref.invalidate(pluginGalleryProvider(widget.channel));
        ref.read(libraryRefreshTickProvider.notifier).bump();
      } else {
        throw const FormatException(
          'External catalog install requires downloading the signed package URL.',
        );
      }
      if (!mounted) return;
      setState(() {
        _feedback = '${update.name} → v${update.latestVersion}';
        _updates = _updates.where((u) => u.id != update.id).toList();
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _updatingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final locale = Localizations.maybeLocaleOf(context);
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('plugin_updates_catalog_url_input'),
                  controller: _catalogCtrl,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: FiraLocaleText.resolve(
                      locale,
                      en: 'Optional HTTPS catalog URL',
                      zhHans: '可选自定义 HTTPS 目录 URL',
                      zhHant: '可選自訂 HTTPS 目錄 URL',
                      ja: '任意の HTTPS カタログ URL',
                    ),
                    hintText: 'https://example.org/plugins.json',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _check(),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              OutlinedButton.icon(
                key: const Key('plugin_updates_recheck_btn'),
                onPressed: _loading ? null : _check,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(
                  FiraLocaleText.resolve(
                    locale,
                    en: 'Check',
                    zhHans: '检查',
                    zhHant: '檢查',
                    ja: '確認',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          if (_feedback != null) ...[
            FiraSurfaceCard(
              padding: const EdgeInsets.all(FiraSpacing.sm),
              child: Text(_feedback!, style: textTheme.bodySmall),
            ),
            const SizedBox(height: FiraSpacing.sm),
          ],
          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.all(FiraSpacing.sm),
              decoration: BoxDecoration(
                color: colors.danger.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(FiraRadius.sm),
                border: Border.all(
                  color: colors.danger.withValues(alpha: 0.35),
                  width: 0.75,
                ),
              ),
              child: Text(
                _error!,
                style: textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: FiraSpacing.xl),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_updates.isEmpty)
            FiraSurfaceCard(
              padding: const EdgeInsets.all(FiraSpacing.lg),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    color: colors.success,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      FiraLocaleText.resolve(
                        locale,
                        en: 'All installed plugins are up to date.',
                        zhHans: '所有已安装插件均为最新版本。',
                        zhHant: '所有已安裝外掛皆為最新版本。',
                        ja: 'すべてのインストール済みプラグインは最新です。',
                      ),
                      style: textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (final u in _updates)
                  Padding(
                    padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                    child: FiraSurfaceCard(
                      key: Key('plugin_update_card_${u.id}'),
                      padding: const EdgeInsets.all(FiraSpacing.md),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: FiraSpacing.xs,
                                  runSpacing: FiraSpacing.xs,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      u.name,
                                      style: textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    FiraMetaTag(
                                      label: u.verified
                                          ? l10n.pluginsVerified
                                          : 'UNVERIFIED',
                                      tone: u.verified
                                          ? FiraMetaTagTone.success
                                          : FiraMetaTagTone.neutral,
                                    ),
                                    FiraMetaTag(label: u.sourceLabel),
                                  ],
                                ),
                                const SizedBox(height: FiraSpacing.xs),
                                Text(
                                  'v${u.installedVersion} → v${u.latestVersion}',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                                if (u.changelog != null &&
                                    u.changelog!.trim().isNotEmpty) ...[
                                  const SizedBox(height: FiraSpacing.xs),
                                  Text(
                                    u.changelog!.trim(),
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: FiraSpacing.sm),
                          FilledButton(
                            key: Key('plugin_update_apply_${u.id}'),
                            onPressed: _updatingId != null
                                ? null
                                : () => _applyUpdate(u),
                            child: _updatingId == u.id
                                ? const SizedBox.square(
                                    dimension: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    FiraLocaleText.resolve(
                                      locale,
                                      en: 'Update',
                                      zhHans: '更新',
                                      zhHant: '更新',
                                      ja: '更新',
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: FiraSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(l10n.connectClose),
            ),
          ),
        ],
      ),
    );
  }
}
