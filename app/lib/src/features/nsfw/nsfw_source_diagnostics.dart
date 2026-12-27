// Cloudflare / anti-bot challenge detection & clear upstream website/source
// error attribution for NSFW Online Hub and SurfSave.
//
// Safety invariant: Detection is strictly passive (inspecting HTTP status,
// headers, and response body). Fira Player NEVER solves, clicks through, or
// bypasses challenges programmatically; it only surfaces a clear prompt and
// opens a visible interactive browser for the user to verify manually.

import 'package:material_ui/material_ui.dart';

import 'nsfw_online_models.dart';

/// Passive detector for Cloudflare / anti-bot human verification pages and
/// Cloudflare origin-outage status codes (HTTP 520–530).
abstract final class NsfwCfDetector {
  static const List<String> _strongBodyMarkers = <String>[
    'cdn-cgi/challenge-platform',
    'cdn-cgi/l/chk_jschl',
    '_cf_chl_opt',
    'window._cf_chl',
    'cf-chl-bypass',
    'cf-chl-widget',
    'challenges.cloudflare.com/turnstile',
    'cf-turnstile',
    'attention required! | cloudflare',
    'checking your browser before accessing',
    '<title>just a moment...',
    '<title>just a moment',
  ];

  static const List<String> _contextualBodyMarkers = <String>[
    'just a moment',
    'enable javascript and cookies to continue',
    'verify you are human',
    'ddos protection by cloudflare',
    'cloudflare ray id',
    'performance & security by cloudflare',
    'human verification',
  ];

  /// Case-insensitive lookup in a flat HTTP header map.
  static String? findHeaderIgnoreCase(Map<String, String> headers, String key) {
    final target = key.trim().toLowerCase();
    for (final e in headers.entries) {
      if (e.key.trim().toLowerCase() == target) return e.value;
    }
    return null;
  }

  /// True for Cloudflare origin-down / unreachable status codes (`520..530`),
  /// which indicate the remote origin server is broken (NOT a human check).
  static bool isCloudflareOriginOutageStatus(int? statusCode) =>
      statusCode != null && statusCode >= 520 && statusCode <= 530;

  /// Returns true when the HTTP response represents a Cloudflare or anti-bot
  /// human-verification interstitial that the user can complete interactively
  /// in the built-in browser.
  static bool isCloudflareChallenge({
    int? statusCode,
    Map<String, String> headers = const {},
    String? body,
  }) {
    // 520-530 are origin server outage errors, not interactive human checks.
    if (isCloudflareOriginOutageStatus(statusCode)) return false;

    final cfMitigated = findHeaderIgnoreCase(
      headers,
      'cf-mitigated',
    )?.toLowerCase();
    if (cfMitigated != null && cfMitigated.contains('challenge')) {
      return true;
    }

    final lowerBody = (body ?? '').toLowerCase();
    if (lowerBody.isEmpty) return false;

    // Strong Cloudflare challenge markers in HTML (even on HTTP 200/403/503).
    for (final marker in _strongBodyMarkers) {
      if (lowerBody.contains(marker)) return true;
    }

    // Contextual markers paired with 403/503/429 or Cloudflare response headers.
    final server = findHeaderIgnoreCase(headers, 'server')?.toLowerCase() ?? '';
    final hasCfHeader =
        server.contains('cloudflare') ||
        findHeaderIgnoreCase(headers, 'cf-ray') != null;
    final isChallengeStatus =
        statusCode == 403 || statusCode == 503 || statusCode == 429;
    if (isChallengeStatus || hasCfHeader) {
      for (final marker in _contextualBodyMarkers) {
        if (lowerBody.contains(marker)) return true;
      }
    }

    return false;
  }
}

/// Structured, user-facing attribution for an NSFW online source or website failure.
@immutable
class NsfwSourceErrorAttribution {
  const NsfwSourceErrorAttribution({
    required this.failureCode,
    required this.isCloudflareChallenge,
    required this.isUpstreamWebsiteFault,
    required this.isLocalPolicyBlock,
    required this.headline,
    required this.explanation,
    required this.canOpenBrowser,
    required this.canSwitchSource,
    this.statusCode,
  });

  final NsfwSourceFailureCode failureCode;
  final bool isCloudflareChallenge;
  final bool isUpstreamWebsiteFault;
  final bool isLocalPolicyBlock;
  final String headline;
  final String explanation;
  final bool canOpenBrowser;
  final bool canSwitchSource;
  final int? statusCode;
}

enum _DiagLang { en, zhHans, zhHant, ja }

_DiagLang _resolveDiagLang(Locale locale) {
  switch (locale.languageCode) {
    case 'ja':
      return _DiagLang.ja;
    case 'zh':
      if (locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK' ||
          locale.countryCode == 'MO') {
        return _DiagLang.zhHant;
      }
      return _DiagLang.zhHans;
    default:
      return _DiagLang.en;
  }
}

/// Translates any [NsfwSourceFailure] into clear, unambiguous 4-locale guidance
/// explaining whether the issue is a Cloudflare human check or an upstream
/// website/source fault (NOT a Fira Player bug).
abstract final class NsfwSourceDiagnostics {
  static String _pick(
    _DiagLang lang, {
    required String en,
    required String zh,
    required String zhHant,
    required String ja,
  }) => switch (lang) {
    _DiagLang.en => en,
    _DiagLang.zhHans => zh,
    _DiagLang.zhHant => zhHant,
    _DiagLang.ja => ja,
  };

  static NsfwSourceErrorAttribution attribute(
    NsfwSourceFailure failure,
    Locale locale, {
    String? sourceName,
  }) {
    final lang = _resolveDiagLang(locale);
    final status = failure.statusCode;
    final prefix = (sourceName != null && sourceName.trim().isNotEmpty)
        ? '${sourceName.trim()} · '
        : '';

    switch (failure.code) {
      case NsfwSourceFailureCode.cloudflareChallenge:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: true,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Cloudflare human verification required', zh: '目标网站需要 Cloudflare 人机验证', zhHant: '目標網站需要 Cloudflare 人機驗證', ja: 'Cloudflare 人間認証が必要です')}',
          explanation: _pick(
            lang,
            en: 'The remote website requires a human check — this is NOT a Fira Player issue. Open the built-in browser to verify manually, then tap "Done, Retry".',
            zh: '对方网站开启了人机验证拦截（并非 Fira Player 问题）。请点击下方按钮打开内置浏览器手动完成验证，完成后将自动同步会话并继续。',
            zhHant: '對方網站開啟了人機驗證攔截（並非 Fira Player 問題）。請點擊下方按鈕開啟內建瀏覽器手動完成驗證，完成後將自動同步工作階段並繼續。',
            ja: '接続先サイトが人間認証を求めています（Fira Player の不具合ではありません）。内蔵ブラウザで手動認証を完了後、再試行してください。',
          ),
        );

      case NsfwSourceFailureCode.serverError:
        final isCfOrigin = NsfwCfDetector.isCloudflareOriginOutageStatus(status);
        final codeTag = status != null ? '$status' : '5xx';
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${isCfOrigin ? _pick(lang, en: 'Remote website server is unreachable (HTTP $codeTag)', zh: '对方网站服务器宕机或无响应 (HTTP $codeTag)', zhHant: '對方網站伺服器當機或無回應 (HTTP $codeTag)', ja: '接続先サーバーが応答していません (HTTP $codeTag)') : _pick(lang, en: 'Remote website or source error (HTTP $codeTag)', zh: '对方网站或片源服务器故障 (HTTP $codeTag)', zhHant: '對方網站或片源伺服器故障 (HTTP $codeTag)', ja: '接続先サイトまたはソースの障害 (HTTP $codeTag)')}',
          explanation: _pick(
            lang,
            en: 'The remote website or upstream source is currently down or returning server errors — NOT a Fira Player bug. Switch to another source, retry later, or inspect it in the built-in browser.',
            zh: '这是对方网站或片源接口本身出现故障/不可用，不是 Fira Player 软件问题。建议切换其他线路或片源、稍后重试，或在内置浏览器打开确认网站状态。',
            zhHant: '這是對方網站或片源介面本身發生故障/無法存取，並非 Fira Player 軟體問題。建議切換其他線路或片源、稍後重試，或在內建瀏覽器開啟確認網站狀態。',
            ja: '接続先サイトまたは上流ソース側の障害です（Fira Player の不具合ではありません）。別のソースへ切り替えるか、内蔵ブラウザで状況を確認してください。',
          ),
        );

      case NsfwSourceFailureCode.dnsError:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Remote website domain unreachable (DNS)', zh: '对方网站域名无法解析 (DNS 失败)', zhHant: '對方網站網域無法解析 (DNS 失敗)', ja: '接続先ドメインを解決できません (DNS)')}',
          explanation: _pick(
            lang,
            en: 'The upstream site domain could not be resolved (expired, moved, or blocked by your network) — NOT a Fira Player bug. Update the source URL or switch to another source.',
            zh: '对方网站域名可能已失效、更换或被当前网络拦截，并非 Fira Player 问题。请检查片源地址或切换其他片源。',
            zhHant: '對方網站網域可能已失效、更換或遭目前網路封鎖，並非 Fira Player 問題。請檢查片源網址或切換其他片源。',
            ja: '接続先ドメインが失効・移転またはネットワークにより遮断されています（Fira Player の問題ではありません）。ソースURLを確認するか別ソースへ切り替えてください。',
          ),
        );

      case NsfwSourceFailureCode.tlsError:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Remote website SSL/TLS certificate error', zh: '对方网站 HTTPS / TLS 证书异常', zhHant: '對方網站 HTTPS / TLS 憑證異常', ja: '接続先サイトの SSL/TLS 証明書エラー')}',
          explanation: _pick(
            lang,
            en: 'The remote website has an invalid or expired HTTPS certificate — an upstream website issue, NOT a Fira Player bug. Switch to another source or inspect in the built-in browser.',
            zh: '目标站点的 SSL/TLS 安全证书已过期或配置异常，属于对方网站本身问题（非 Fira Player 故障）。请切换其他片源或在内置浏览器查看。',
            zhHant: '目標站點的 SSL/TLS 安全憑證已過期或設定異常，屬於對方網站本身問題（非 Fira Player 故障）。請切換其他片源或在內建瀏覽器檢視。',
            ja: '接続先サイトの HTTPS 証明書が無効または期限切れです（Fira Player の不具合ではありません）。別のソースへ切り替えてください。',
          ),
        );

      case NsfwSourceFailureCode.timeout:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Remote website timed out', zh: '连接对方网站超时', zhHant: '連線對方網站逾時', ja: '接続先サイトがタイムアウトしました')}',
          explanation: _pick(
            lang,
            en: 'The remote website or upstream source did not respond in time — this is a site/network issue, NOT a Fira Player bug. Try switching sources or retrying.',
            zh: '对方网站或片源服务器响应超时，属于目标网站或当前网络线路问题（非 Fira Player 故障）。请尝试切换其他线路/片源或重试。',
            zhHant: '對方網站或片源伺服器回應逾時，屬於目標網站或目前網路線路問題（非 Fira Player 故障）。請嘗試切換其他線路/片源或重試。',
            ja: '接続先サイトまたはソースからの応答がありませんでした（Fira Player の不具合ではありません）。ソース切替または再試行をお試しください。',
          ),
        );

      case NsfwSourceFailureCode.authRequired:
        final codeTag = status != null ? 'HTTP $status' : '401/403';
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Remote site denied access ($codeTag)', zh: '对方网站拒绝访问 ($codeTag)', zhHant: '對方網站拒絕存取 ($codeTag)', ja: '接続先サイトにアクセス拒否されました ($codeTag)')}',
          explanation: _pick(
            lang,
            en: 'The remote site blocked this request (may require login, cookies, or human verification) — NOT a Fira Player bug. Open the built-in browser to check/verify, or switch sources.',
            zh: '对方网站拒绝了当前请求（可能需要登录、Cookie 或人机验证），属于对方站点限制（非 Fira Player 问题）。可在内置浏览器打开验证或切换其他片源。',
            zhHant: '對方網站拒絕了目前請求（可能需要登入、Cookie 或人機驗證），屬於對方站點限制（非 Fira Player 問題）。可在內建瀏覽器開啟驗證或切換其他片源。',
            ja: '接続先サイトによりアクセスが拒否されました（ログイン・Cookie・人間認証が必要な場合があります。Fira Player の不具合ではありません）。',
          ),
        );

      case NsfwSourceFailureCode.notFound:
      case NsfwSourceFailureCode.gone:
        final codeTag = status != null ? 'HTTP $status' : '404/410';
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Resource missing or removed on remote site ($codeTag)', zh: '对方网站资源不存在或已下架 ($codeTag)', zhHant: '對方網站資源不存在或已下架 ($codeTag)', ja: '接続先サイトに動画・API が見つかりません ($codeTag)')}',
          explanation: _pick(
            lang,
            en: 'The video or API endpoint no longer exists on the remote source — NOT a Fira Player bug. Please switch to another source or line.',
            zh: '该接口或视频在对方网站已失效/下架，并非 Fira Player 问题。请切换其他线路或片源重试。',
            zhHant: '該介面或影片在對方網站已失效/下架，並非 Fira Player 問題。請切換其他線路或片源重試。',
            ja: '接続先サイト上で動画または API が削除・無効化されています（Fira Player の問題ではありません）。別ソースへ切り替えてください。',
          ),
        );

      case NsfwSourceFailureCode.emptyStream:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'No playable stream returned by source', zh: '对方片源未返回有效播放地址', zhHant: '對方片源未回傳有效播放網址', ja: 'ソースから再生可能なストリームが返されませんでした')}',
          explanation: _pick(
            lang,
            en: 'The upstream website or source returned an empty or broken stream — NOT a Fira Player bug. Switch to another source or open the page in the built-in browser.',
            zh: '对方网站或片源未提供可播放的视频流（链接可能已失效或需要网页验证），并非 Fira Player 播放器问题。请切换其他片源或在内置浏览器中打开。',
            zhHant: '對方網站或片源未提供可播放的視訊串流（連結可能已失效或需要網頁驗證），並非 Fira Player 播放器問題。請切換其他片源或在內建瀏覽器中開啟。',
            ja: '上流サイトまたはソースから有効な再生URLが取得できませんでした（Fira Player の不具合ではありません）。別ソース切替または内蔵ブラウザをお試しください。',
          ),
        );

      case NsfwSourceFailureCode.rateLimited:
      case NsfwSourceFailureCode.geoRestricted:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${failure.code == NsfwSourceFailureCode.rateLimited ? _pick(lang, en: 'Remote site rate-limited requests (HTTP 429)', zh: '对方网站触发访问限流 (HTTP 429)', zhHant: '對方網站觸發存取限流 (HTTP 429)', ja: '接続先サイトによりレート制限されました (429)') : _pick(lang, en: 'Remote site blocked this region (HTTP 451)', zh: '对方网站限制当前地区访问 (HTTP 451)', zhHant: '對方網站限制目前地區存取 (HTTP 451)', ja: '接続先サイトにより地域制限されています (451)')}',
          explanation: _pick(
            lang,
            en: 'This restriction is enforced by the remote website — NOT a Fira Player bug. Wait a moment, verify in the built-in browser, or switch to another source.',
            zh: '该限制由对方网站主动施加，并非 Fira Player 问题。请稍后重试、在内置浏览器打开验证，或切换其他片源。',
            zhHant: '該限制由對方網站主動施加，並非 Fira Player 問題。請稍後重試、在內建瀏覽器開啟驗證，或切換其他片源。',
            ja: '接続先サイト側による制限です（Fira Player の不具合ではありません）。時間をおくか別ソースをご利用ください。',
          ),
        );

      case NsfwSourceFailureCode.parseError:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Remote source returned invalid or changed data', zh: '对方片源返回格式异常或已改版', zhHant: '對方片源回傳格式異常或已改版', ja: 'ソースの応答形式が不正または変更されました')}',
          explanation: _pick(
            lang,
            en: 'The remote website returned unexpected HTML/data instead of the expected source format (it may have changed or be under protection) — NOT a Fira Player bug. Check it in the built-in browser or switch sources.',
            zh: '对方网站返回了异常页面或已更改接口结构（可能触发了防护或维护页），并非 Fira Player 问题。可在内置浏览器打开检查或切换其他片源。',
            zhHant: '對方網站回傳了異常頁面或已變更介面結構（可能觸發了防護或維護頁），並非 Fira Player 問題。可在內建瀏覽器開啟檢查或切換其他片源。',
            ja: '接続先サイトが想定外の形式を返しました（仕様変更や保護ページの可能性があります。Fira Player の不具合ではありません）。',
          ),
        );

      case NsfwSourceFailureCode.ssrfBlocked:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: false,
          isLocalPolicyBlock: true,
          statusCode: status,
          canOpenBrowser: false,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Blocked by local URL / LAN safety policy', zh: '已拦截不安全地址或局域网访问策略', zhHant: '已攔截不安全網址或區網存取策略', ja: '安全ポリシーにより URL がブロックされました')}',
          explanation: failure.message.trim().isNotEmpty
              ? failure.message
              : _pick(
                  lang,
                  en: 'Enable "Allow LAN" on self-hosted sources, or use a valid public http(s) URL.',
                  zh: '如为自建局域网服务，请在片源设置中开启「允许局域网地址」；否则请填写有效的 http/https 地址。',
                  zhHant: '如為自建區網服務，請在片源設定中開啟「允許區域網路位址」；否則請填寫有效的 http/https 網址。',
                  ja: '自前 LAN サーバーの場合はソース設定で「LAN を許可」を有効にしてください。',
                ),
        );

      case NsfwSourceFailureCode.network:
        return NsfwSourceErrorAttribution(
          failureCode: failure.code,
          isCloudflareChallenge: false,
          isUpstreamWebsiteFault: true,
          isLocalPolicyBlock: false,
          statusCode: status,
          canOpenBrowser: true,
          canSwitchSource: true,
          headline:
              '$prefix${_pick(lang, en: 'Cannot reach remote website or source', zh: '无法连接到对方网站或片源', zhHant: '無法連線到對方網站或片源', ja: '接続先サイトまたはソースに接続できません')}',
          explanation: _pick(
            lang,
            en: 'The remote website or upstream source is unreachable or dropped the connection — NOT a Fira Player bug. Try switching sources, checking in the built-in browser, or retrying.',
            zh: '对方网站无法访问或主动断开了连接，这是目标网站或网络线路问题，不是 Fira Player 问题。请切换其他线路/片源、重试或在内置浏览器打开检查。',
            zhHant: '對方網站無法存取或主動中斷了連線，這是目標網站或網路線路問題，不是 Fira Player 問題。請切換其他線路/片源、重試或在內建瀏覽器開啟檢查。',
            ja: '接続先サイトへ到達できないか接続が切断されました（Fira Player の不具合ではありません）。別ソース切替や内蔵ブラウザでの確認をお試しください。',
          ),
        );
    }
  }
}
