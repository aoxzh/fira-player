// Opt-in self-signed / untrusted TLS certificate guard for HTTPS sources
// (WebDAV, OpenList, Jellyfin, Emby, Plex).
//
// Security invariant: `allow_insecure_tls` defaults strictly to `false` and
// is NEVER enabled silently. Users must explicitly confirm the security risk
// before bypassing certificate verification for a single source.

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

/// Returns `true` when [error] indicates an HTTPS TLS certificate verification
/// failure (self-signed cert, unknown CA, expired cert, or hostname mismatch).
bool isTlsCertificateError(Object error) {
  final msg = '$error'.toLowerCase();
  if (msg.isEmpty) return false;
  const markers = <String>[
    'self-signed',
    'self signed',
    'unknownissuer',
    'unknown issuer',
    'invalidcertificate',
    'invalid certificate',
    'badcertificate',
    'bad certificate',
    'certificate verify failed',
    'cert_verify',
    'x509',
    'untrusted root',
    'untrusted certificate',
    'notvalidforname',
    'hostname mismatch',
    'certificateexpired',
    'certificate expired',
    'tls handshake',
    'ssl handshake',
    'invalid peer certificate',
    'peer certificate',
    'webpki',
    'rustls',
  ];
  for (final marker in markers) {
    if (msg.contains(marker)) return true;
  }
  return msg.contains('certificate') &&
      (msg.contains('tls') ||
          msg.contains('ssl') ||
          msg.contains('https') ||
          msg.contains('verify') ||
          msg.contains('untrusted') ||
          msg.contains('invalid'));
}

/// Returns `true` when the given source [kind] or [address] can use HTTPS TLS.
bool supportsTlsCertificateOption(String kind, String address) {
  final lowerKind = kind.trim().toLowerCase();
  if (lowerKind == 'webdav' ||
      lowerKind == 'openlist' ||
      lowerKind == 'jellyfin' ||
      lowerKind == 'emby' ||
      lowerKind == 'plex') {
    return true;
  }
  return address.trim().toLowerCase().startsWith('https://');
}

/// Shows an explicit security confirmation dialog before enabling
/// `allow_insecure_tls` for a specific source.
///
/// Returns `true` only when the user explicitly confirms.
Future<bool> showInsecureTlsConfirmDialog(
  BuildContext context, {
  required String endpointLabel,
  String? errorDetail,
}) async {
  final locale = Localizations.localeOf(context);
  final colors = context.firaColors;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('insecure_tls_confirm_dialog'),
      icon: Icon(
        Icons.gpp_maybe_rounded,
        size: 32,
        color: colors.warning,
      ),
      title: Text(
        _tlsLocaleText(
          locale,
          en: 'Allow Untrusted TLS Certificate?',
          zhHans: '允许不受信任的 TLS 证书？',
          zhHant: '允許不受信任的 TLS 憑證？',
          ja: '信頼されていない TLS 証明書を許可しますか？',
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _tlsLocaleText(
                locale,
                en: 'Disabling HTTPS certificate verification allows self-signed or private LAN certificates for this source only, but reduces protection against man-in-the-middle attacks on untrusted networks.',
                zhHans:
                    '关闭 HTTPS 证书校验后，仅会针对此媒体源放行自签名或内网私有证书；但在不受信任的网络环境下，可能面临中间人劫持风险。请仅对您信任的私人 NAS / 局域网服务启用。',
                zhHant:
                    '關閉 HTTPS 憑證驗證後，僅會針對此媒體來源放行自簽或內網私有憑證；但在不受信任的網路環境下，可能面臨中間人攻擊風險。請僅對您信任的私人 NAS / 區域網路服務啟用。',
                ja: 'HTTPS 証明書検証を無効にすると、このソースに限り自己署名・プライベート証明書を許可しますが、信頼できないネットワークでは中間者攻撃のリスクが高まります。信頼できる自宅 NAS / LAN サーバーのみ有効にしてください。',
              ),
              style: Theme.of(ctx).textTheme.bodyMedium,
            ),
            if (endpointLabel.trim().isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(FiraSpacing.sm),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                ),
                child: Text(
                  endpointLabel.trim(),
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: colors.onSurface,
                  ),
                ),
              ),
            ],
            if (errorDetail != null && errorDetail.trim().isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                errorDetail.trim(),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: colors.danger,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('insecure_tls_cancel_btn'),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(
            _tlsLocaleText(
              locale,
              en: 'Keep Strict Verification',
              zhHans: '保持严格校验',
              zhHant: '保持嚴格驗證',
              ja: '厳格な検証を維持',
            ),
          ),
        ),
        FilledButton.icon(
          key: const Key('insecure_tls_confirm_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: colors.warning,
            foregroundColor: Colors.black,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          icon: const Icon(Icons.shield_outlined, size: 17),
          label: Text(
            _tlsLocaleText(
              locale,
              en: 'Allow Self-Signed TLS',
              zhHans: '确认允许自签名证书',
              zhHant: '確認允許自簽憑證',
              ja: '自己署名証明書を許可',
            ),
          ),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Reusable opt-in switch card for `allow_insecure_tls` inside source dialogs.
///
/// Enabling always prompts [showInsecureTlsConfirmDialog] first; disabling is immediate.
class InsecureTlsToggleCard extends StatelessWidget {
  const InsecureTlsToggleCard({
    super.key,
    this.switchKey = const Key('source_allow_insecure_tls_switch'),
    required this.value,
    required this.enabled,
    required this.endpointLabel,
    required this.onChanged,
  });

  final Key switchKey;
  final bool value;
  final bool enabled;
  final String endpointLabel;
  final ValueChanged<bool> onChanged;

  Future<void> _handleToggle(BuildContext context, bool next) async {
    if (!next) {
      onChanged(false);
      return;
    }
    final confirmed = await showInsecureTlsConfirmDialog(
      context,
      endpointLabel: endpointLabel,
    );
    if (confirmed) {
      onChanged(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    return FiraSurfaceCard(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.xs,
      ),
      selected: value,
      child: Material(
        type: MaterialType.transparency,
        child: SwitchListTile(
          key: switchKey,
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: value,
          onChanged: enabled ? (v) => _handleToggle(context, v) : null,
          secondary: Icon(
            value ? Icons.gpp_maybe_rounded : Icons.verified_user_outlined,
            size: 20,
            color: value ? colors.warning : colors.onSurfaceVariant,
          ),
          title: Text(
            _tlsLocaleText(
              locale,
              en: 'Allow Self-Signed / Untrusted TLS Certificate',
              zhHans: '允许自签名 / 不受信任的 TLS 证书',
              zhHant: '允許自簽 / 不受信任的 TLS 憑證',
              ja: '自己署名 / 信頼されない TLS 証明書を許可',
            ),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            value
                ? _tlsLocaleText(
                    locale,
                    en: 'Enabled for this source only — certificate checks are bypassed.',
                    zhHans: '仅对此媒体源生效：已跳过 HTTPS 证书信任校验。',
                    zhHant: '僅對此媒體來源生效：已略過 HTTPS 憑證信任驗證。',
                    ja: 'このソースのみ有効：HTTPS 証明書検証をバイパスしています。',
                  )
                : _tlsLocaleText(
                    locale,
                    en: 'Off by default. Enable only for private LAN/NAS servers with self-signed HTTPS.',
                    zhHans: '默认关闭。仅当私网 NAS / 媒体服务器使用自签名 HTTPS 证书时开启。',
                    zhHant: '預設關閉。僅當私網 NAS / 媒體伺服器使用自簽 HTTPS 憑證時開啟。',
                    ja: '既定はオフ。自己署名 HTTPS を使うプライベート NAS / サーバーのみ有効化してください。',
                  ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: value ? colors.warning : colors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

String _tlsLocaleText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => switch (locale.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};
