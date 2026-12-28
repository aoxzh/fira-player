// Saved NAS / network server preset helpers for reusing host, share, username,
// and keychain credentialRef when adding multiple folders from the same server.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';

/// 解析用户在「主机」与「共享 / 导出」输入框中的各种写法（Windows UNC `\\nas\Movies\Sub`、
/// `nas\Movies`、粘贴的 `smb://nas/Movies/Sub`、`//nas/Movies`、NFS `nas:/volume1/video` 等），
/// 归一化为 `(base: 'smb://host', share: 'Movies', extraPath: 'Sub')`，避免生成 `smb://\\nas\...` 非法地址。
({String base, String share, String extraPath}) parseNetworkHostInput(
  String kind,
  String rawHost,
  String rawShare,
) {
  List<String> segs(String s) => s
      .split(RegExp(r'[\\/]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty && e != '.')
      .toList();

  var host = rawHost.trim();
  final scheme = switch (kind) {
    'smb' => 'smb',
    'nfs' => 'nfs',
    _ => kind,
  };
  if (kind != 'smb' && kind != 'nfs') {
    return (base: host, share: rawShare.trim(), extraPath: '');
  }

  // 粘贴的 nfs 经典写法 `host:/export/path`
  if (kind == 'nfs' && !host.contains('://')) {
    final m = RegExp(r'^([^/\\:]+(?::\d+)?):(/.*)$').firstMatch(host);
    if (m != null) {
      final export = rawShare.trim().isNotEmpty ? rawShare.trim() : m.group(2)!;
      return (base: 'nfs://${m.group(1)}', share: export, extraPath: '');
    }
  }

  var hostPart = host;
  var pathPart = <String>[];
  final schemeIdx = host.indexOf('://');
  if (schemeIdx >= 0) {
    final rest = host.substring(schemeIdx + 3).replaceAll('\\', '/');
    final slash = rest.indexOf('/');
    hostPart = slash >= 0 ? rest.substring(0, slash) : rest;
    pathPart = slash >= 0 ? segs(rest.substring(slash)) : <String>[];
  } else {
    final parts = segs(host);
    hostPart = parts.isNotEmpty ? parts.first : '';
    pathPart = parts.length > 1 ? parts.sublist(1) : <String>[];
  }

  if (kind == 'nfs') {
    final shareRaw = rawShare.trim();
    final export = shareRaw.isNotEmpty
        ? (shareRaw.startsWith('/') ? shareRaw : '/$shareRaw')
        : (pathPart.isEmpty ? '' : '/${pathPart.join('/')}');
    return (base: hostPart.isEmpty ? '' : '$scheme://$hostPart', share: export, extraPath: '');
  }

  final shareSegs = segs(rawShare);
  final all = shareSegs.isNotEmpty ? shareSegs : pathPart;
  final share = all.isNotEmpty ? all.first : '';
  final extra = [
    if (shareSegs.isNotEmpty) ...shareSegs.skip(1) else ...pathPart.skip(1),
  ].join('/');
  return (
    base: hostPart.isEmpty ? '' : '$scheme://$hostPart',
    share: share,
    extraPath: extra,
  );
}

String _safeDecodeComponent(String raw) {
  try {
    return Uri.decodeComponent(raw);
  } catch (_) {
    return raw;
  }
}

/// Percent-encodes an SMB share name segment so spaces, `#`, `%`, `?`, and CJK
/// characters are preserved safely when serialized as an `smb://host/share` URL.
String buildEncodedSmbAddress(String base, String share) {
  final cleanBase = base.trim().replaceFirst(RegExp(r'/+$'), '');
  if (cleanBase.isEmpty) return '';
  final cleanShare = share.trim();
  if (cleanShare.isEmpty) return cleanBase;
  return '$cleanBase/${Uri.encodeComponent(cleanShare)}';
}

/// Parses an existing saved SMB/NFS/WebDAV address back into `(hostOrUrl, decodedShareOrExport)`.
(String, String) parseExistingNetworkAddress(String kind, String addr) {
  final trimmed = addr.trim();
  if (kind == 'smb') {
    if (trimmed.toLowerCase().startsWith('smb://')) {
      final rest = trimmed.substring(6);
      final slashIdx = rest.indexOf('/');
      if (slashIdx < 0) return (rest, '');
      final host = rest.substring(0, slashIdx);
      final afterSlash = rest.substring(slashIdx + 1);
      final nextSlash = afterSlash.indexOf('/');
      final rawShare =
          nextSlash < 0 ? afterSlash : afterSlash.substring(0, nextSlash);
      return (host, _safeDecodeComponent(rawShare));
    }
  } else if (kind == 'nfs') {
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.scheme == 'nfs') {
      final host = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
      return (host, _safeDecodeComponent(uri.path));
    }
  }
  return (trimmed, '');
}

const Set<String> kReusableNetworkSourceKinds = <String>{
  'smb',
  'webdav',
  'openlist',
  'nfs',
  'sftp',
};

/// Returns whether [kind] is a reusable network filesystem protocol.
bool isReusableNetworkSourceKind(String kind) =>
    kReusableNetworkSourceKinds.contains(kind.trim().toLowerCase());

/// Normalizes a network host/URL input into its canonical server origin
/// (`smb://host`, `nfs://host`, `https://host:port`, `sftp://host:port`) so
/// editing only a WebDAV/OpenList/SFTP subpath preserves credential reuse
/// while changing server host/port immediately invalidates it.
String parseNetworkHostOrigin(String kind, String rawHost) {
  final k = kind.trim().toLowerCase();
  final trimmed = rawHost.trim();
  if (trimmed.isEmpty) return '';
  if (k == 'smb' || k == 'nfs') {
    return parseNetworkHostInput(k, trimmed, '').base.toLowerCase();
  }
  final withScheme = trimmed.contains('://')
      ? trimmed
      : switch (k) {
          'sftp' => 'sftp://$trimmed',
          'webdav' || 'openlist' => 'http://$trimmed',
          _ => trimmed,
        };
  final uri = Uri.tryParse(withScheme);
  if (uri != null && uri.host.isNotEmpty) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    return uri.hasPort ? '$scheme://$host:${uri.port}' : '$scheme://$host';
  }
  return trimmed.toLowerCase();
}

/// Extracts the displayable host/authority label for a saved network [FiraSource].
String extractSavedNetworkHostLabel(FiraSource src) {
  final addr = src.addresses.isNotEmpty ? src.addresses.first.trim() : '';
  if (addr.isEmpty) return src.name;
  final k = src.kind.trim().toLowerCase();
  if (k == 'smb' || k == 'nfs') {
    final parsed = parseExistingNetworkAddress(k, addr);
    if (parsed.$1.isNotEmpty) return parsed.$1;
    return addr;
  }
  final withScheme = addr.contains('://')
      ? addr
      : (k == 'sftp' ? 'sftp://$addr' : 'http://$addr');
  final uri = Uri.tryParse(withScheme);
  if (uri != null && uri.host.isNotEmpty) {
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }
  return addr;
}

/// Deduplicates saved network sources by `(kind, host, username, credentialRef)`
/// so the user can 1-tap reuse a previously configured NAS IP + keychain password
/// when adding additional folders from the same server.
List<FiraSource> dedupeSavedNetworkHostTemplates(List<FiraSource> sources) {
  final byKey = <String, FiraSource>{};
  for (final s in sources) {
    final kind = s.kind.trim().toLowerCase();
    if (!isReusableNetworkSourceKind(kind) || s.addresses.isEmpty) continue;
    final host = extractSavedNetworkHostLabel(s).toLowerCase();
    if (host.isEmpty) continue;
    final user = (s.username ?? '').trim().toLowerCase();
    final key = '$kind|$host|$user|${s.credentialRef ?? ''}';
    final existing = byKey[key];
    if (existing == null ||
        (!existing.hasSavedCredential && s.hasSavedCredential)) {
      byKey[key] = s;
    }
  }
  return byKey.values.toList(growable: false);
}

/// Suggests a concise display name from [rootPath] (e.g. `Movies/SciFi` -> `SciFi`),
/// falling back to [share] or [fallback] when [rootPath] is empty.
String suggestFolderSourceName(
  String rootPath, {
  String share = '',
  String fallback = '',
}) {
  final segs = rootPath
      .trim()
      .split(RegExp(r'[\\/]'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty && s != '.')
      .toList(growable: false);
  if (segs.isNotEmpty) return segs.last;
  if (share.trim().isNotEmpty) return share.trim();
  return fallback.trim();
}

/// Chip strip allowing 1-tap reuse of saved NAS hosts & keychain credentials
/// inside the Add Network Source dialog.
class SavedNasHostChipsBar extends StatelessWidget {
  const SavedNasHostChipsBar({
    super.key,
    required this.templates,
    required this.busy,
    required this.selectedSourceId,
    required this.onSelectTemplate,
  });

  final List<FiraSource> templates;
  final bool busy;
  final int? selectedSourceId;
  final ValueChanged<FiraSource> onSelectTemplate;

  @override
  Widget build(BuildContext context) {
    if (templates.isEmpty) return const SizedBox.shrink();
    final heading = AppLocalizations.of(context).networkReuseSavedHostHeading;
    final colors = context.firaColors;

    return Padding(
      key: const Key('network_saved_hosts_bar'),
      padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final src in templates)
                ChoiceChip(
                  key: Key('network_saved_host_chip_${src.id}'),
                  avatar: Icon(
                    src.hasSavedCredential
                        ? Icons.vpn_key_outlined
                        : Icons.dns_outlined,
                    size: 15,
                  ),
                  selected: selectedSourceId == src.id,
                  label: Text(
                    _chipLabel(src),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onSelected: busy ? null : (_) => onSelectTemplate(src),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _chipLabel(FiraSource src) {
    final host = extractSavedNetworkHostLabel(src);
    final user = (src.username ?? '').trim();
    final proto = src.kind.toUpperCase();
    return user.isNotEmpty ? '$proto · $user@$host' : '$proto · $host';
  }
}
