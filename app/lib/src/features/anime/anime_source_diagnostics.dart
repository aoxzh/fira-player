// Structured upstream error attribution & Cloudflare anti-bot challenge
// diagnostics for Online Anime (追番 / Kazumi) search, detail/episode parsing,
// and video stream resolution.
//
// Strictly distinguishes:
// 1. Cloudflare / anti-bot human verification (user completes manually in
//    interactive built-in browser — NEVER solved or bypassed programmatically).
// 2. Upstream anime website / route / stream faults (HTTP 5xx/52x, 404,
//    DNS/Socket/TLS failures, timeouts, empty/expired video URLs) — clearly
//    attributed to the upstream site/source ("非 Fira Player 问题").

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'kazumi_stream_extractor.dart';

/// Exception thrown when an upstream anime source responds with a Cloudflare /
/// Turnstile / anti-bot human verification challenge.
class AnimeCloudflareChallengeException implements Exception {
  const AnimeCloudflareChallengeException({
    required this.url,
    this.statusCode,
    this.detail = 'Cloudflare anti-bot challenge',
  });

  final String url;
  final int? statusCode;
  final String detail;

  @override
  String toString() =>
      'HTTP ${statusCode ?? 403} Cloudflare anti-bot challenge ($url): $detail';
}

/// High-level user-facing error attribution category for Online Anime sources.
enum AnimeSourceErrorCategory {
  /// Upstream anime site requires manual Cloudflare / Turnstile / CAPTCHA check.
  cloudflareChallenge,

  /// Upstream site/server/DNS/TLS/timeout/404/5xx/52x fault (not Fira Player).
  upstreamSiteFault,

  /// Source or route returned empty/expired/unplayable video URL or no episodes.
  streamUnavailable,
}

/// Returns true when an HTTP response (status + headers + body) represents a
/// Cloudflare / anti-bot human verification wall rather than a plain 5xx outage.
bool isCloudflareChallengeResponse({
  int? statusCode,
  Map<String, String>? headers,
  String? body,
}) {
  final lowerHeaders = <String, String>{};
  if (headers != null) {
    for (final entry in headers.entries) {
      lowerHeaders[entry.key.toLowerCase()] = entry.value.toLowerCase();
    }
  }

  final cfMitigated = lowerHeaders['cf-mitigated'] ?? '';
  if (cfMitigated.contains('challenge')) {
    return true;
  }

  // Cloudflare 520-526 are origin server outage errors, NOT human verification.
  if (statusCode != null && statusCode >= 520 && statusCode <= 529) {
    return false;
  }

  final text = body ?? '';
  if (text.isNotEmpty && isLikelyCloudflareOrBotWall(text)) {
    return true;
  }

  final server = lowerHeaders['server'] ?? '';
  final hasCfRay = lowerHeaders.containsKey('cf-ray');
  if ((statusCode == 403 || statusCode == 503) &&
      (server.contains('cloudflare') || hasCfRay)) {
    final lowerBody = text.toLowerCase();
    if (lowerBody.contains('challenge') ||
        lowerBody.contains('turnstile') ||
        lowerBody.contains('captcha') ||
        lowerBody.contains('attention required') ||
        lowerBody.contains('just a moment') ||
        lowerBody.contains('verify you are human') ||
        lowerBody.isEmpty) {
      return true;
    }
  }
  return false;
}

/// Returns true when a caught error or error string indicates a Cloudflare /
/// anti-bot human verification challenge.
bool isCloudflareChallengeError(Object? error) {
  if (error == null) return false;
  if (error is AnimeCloudflareChallengeException) return true;
  final status = parseHttpStatusFromError(error);
  // HTTP 520-529 are Cloudflare origin outage errors (upstream site down).
  if (status != null && status >= 520 && status <= 529) {
    return false;
  }
  final msg = error.toString().toLowerCase();
  if (msg.contains('cf-mitigated') ||
      msg.contains('cloudflare') ||
      msg.contains('cdn-cgi/challenge') ||
      msg.contains('just a moment') ||
      msg.contains('attention required') ||
      msg.contains('turnstile') ||
      msg.contains('captcha') ||
      msg.contains('anti-bot') ||
      msg.contains('challenge-platform') ||
      msg.contains('verify you are human') ||
      msg.contains('人机验证')) {
    return true;
  }
  if (status == 403 || msg.contains('http 403') || msg.contains('403 forbidden')) {
    return true;
  }
  return false;
}

/// Immutable diagnostic result with clear Chinese/English user attribution.
@immutable
class AnimeSourceDiagnostic {
  const AnimeSourceDiagnostic({
    required this.category,
    this.httpStatus,
    this.sourceName,
    this.targetUrl,
    required this.technicalCode,
    this.rawError,
  });

  final AnimeSourceErrorCategory category;
  final int? httpStatus;
  final String? sourceName;
  final String? targetUrl;
  final String technicalCode;
  final String? rawError;

  bool get isCloudflare =>
      category == AnimeSourceErrorCategory.cloudflareChallenge;

  bool get isUpstreamSiteFault =>
      category == AnimeSourceErrorCategory.upstreamSiteFault;

  /// Classifies any search / detail / episode-stream error into a structured
  /// user-facing diagnostic.
  factory AnimeSourceDiagnostic.diagnose(
    Object? error, {
    String? sourceName,
    String? targetUrl,
    bool emptyStreamOrEpisodes = false,
  }) {
    final resolvedUrl =
        targetUrl ??
        (error is AnimeCloudflareChallengeException
            ? error.url
            : (error is HttpException ? error.uri?.toString() : null));

    if (error is AnimeCloudflareChallengeException) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.cloudflareChallenge,
        httpStatus: error.statusCode ?? 403,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'CF_CHALLENGE_${error.statusCode ?? 403}',
        rawError: error.toString(),
      );
    }

    if (error == null) {
      return AnimeSourceDiagnostic(
        category: emptyStreamOrEpisodes
            ? AnimeSourceErrorCategory.streamUnavailable
            : AnimeSourceErrorCategory.upstreamSiteFault,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: emptyStreamOrEpisodes ? 'EMPTY_STREAM' : 'UPSTREAM_ERROR',
      );
    }

    final status = parseHttpStatusFromError(error);
    final msg = error.toString();
    final lower = msg.toLowerCase();

    // 1. Cloudflare / Turnstile / Anti-bot human verification.
    if (isCloudflareChallengeError(error)) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.cloudflareChallenge,
        httpStatus: status ?? 403,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'CF_CHALLENGE_${status ?? 403}',
        rawError: msg,
      );
    }

    // 2. Upstream HTTP 520-529 (Cloudflare origin outage errors) & HTTP 5xx.
    if (status != null && status >= 520 && status <= 529) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.upstreamSiteFault,
        httpStatus: status,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'HTTP_$status',
        rawError: msg,
      );
    }
    if (status != null && status >= 500 && status <= 599) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.upstreamSiteFault,
        httpStatus: status,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'HTTP_$status',
        rawError: msg,
      );
    }

    // 3. Upstream HTTP 404 / 410 (removed or broken source page).
    if (status == 404 || status == 410) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.upstreamSiteFault,
        httpStatus: status,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'HTTP_$status',
        rawError: msg,
      );
    }

    // 4. Timeout.
    if (lower.contains('timeout') || lower.contains('timed out')) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.upstreamSiteFault,
        httpStatus: status,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'TIMEOUT',
        rawError: msg,
      );
    }

    // 5. DNS / Socket / TLS / Connection failure.
    if (lower.contains('failed host lookup') ||
        lower.contains('no address associated') ||
        lower.contains('dns')) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.upstreamSiteFault,
        httpStatus: status,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'DNS_FAILED',
        rawError: msg,
      );
    }
    if (lower.contains('handshake') ||
        lower.contains('certificate') ||
        lower.contains('tls') ||
        lower.contains('ssl')) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.upstreamSiteFault,
        httpStatus: status,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'TLS_FAILED',
        rawError: msg,
      );
    }
    if (lower.contains('socket') ||
        lower.contains('connection') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('network is unreachable') ||
        lower.contains('err_connection') ||
        lower.contains('host_not_found')) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.upstreamSiteFault,
        httpStatus: status,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'SOCKET_FAILED',
        rawError: msg,
      );
    }

    // 6. Empty / expired video stream or unparseable upstream response.
    if (emptyStreamOrEpisodes ||
        lower.contains('no_stream_found') ||
        lower.contains('invalid_url') ||
        lower.contains('empty') ||
        lower.contains('expired')) {
      return AnimeSourceDiagnostic(
        category: AnimeSourceErrorCategory.streamUnavailable,
        httpStatus: status,
        sourceName: sourceName,
        targetUrl: resolvedUrl,
        technicalCode: 'EMPTY_STREAM',
        rawError: msg,
      );
    }

    // 7. Other HTTP 4xx or rule/upstream parse failure -> upstream site/source fault.
    return AnimeSourceDiagnostic(
      category: AnimeSourceErrorCategory.upstreamSiteFault,
      httpStatus: status,
      sourceName: sourceName,
      targetUrl: resolvedUrl,
      technicalCode: status != null ? 'HTTP_$status' : 'UPSTREAM_FAULT',
      rawError: msg,
    );
  }

  static Locale _resolveLocale(Locale? locale, bool? isZh) {
    if (locale != null) return locale;
    if (isZh == true) return const Locale('zh');
    return const Locale('en');
  }

  /// Short human-readable title for dialogs and error cards across 4 locales.
  String title({Locale? locale, bool? isZh}) {
    final loc = _resolveLocale(locale, isZh);
    return switch (category) {
      AnimeSourceErrorCategory.cloudflareChallenge => FiraLocaleText.resolve(
        loc,
        en: 'Human Verification Required',
        zhHans: '当前源站需要人机验证',
        zhHant: '目前來源站需要人機驗證',
        ja: '人間による認証が必要です',
      ),
      AnimeSourceErrorCategory.upstreamSiteFault => FiraLocaleText.resolve(
        loc,
        en: 'Upstream Anime Source Unavailable',
        zhHans: '对方动漫源站或线路故障',
        zhHant: '對方動漫來源站或線路故障',
        ja: '外部アニメソースに接続できません',
      ),
      AnimeSourceErrorCategory.streamUnavailable => FiraLocaleText.resolve(
        loc,
        en: 'Source Stream Unavailable',
        zhHans: '当前线路片源失效或无视频流',
        zhHant: '目前線路片源失效或無影片串流',
        ja: '現在の回線の動画ストリームを利用できません',
      ),
    };
  }

  /// Detailed, honest explanation with explicit upstream attribution across 4 locales.
  String message({Locale? locale, bool? isZh}) {
    final loc = _resolveLocale(locale, isZh);
    return switch (category) {
      AnimeSourceErrorCategory.cloudflareChallenge => FiraLocaleText.resolve(
        loc,
        en: 'This upstream anime site triggered a Cloudflare / anti-bot check. Open the built-in browser to complete verification manually, then tap "Verified, Retry".',
        zhHans:
            '当前动漫源站触发了 Cloudflare / 反爬人机验证，请打开内置浏览器手动完成验证，完成后点击「已完成验证，继续重试」即可继续加载。',
        zhHant:
            '目前動漫來源站觸發了 Cloudflare / 反爬蟲人機驗證，請開啟內建瀏覽器手動完成驗證，完成後點擊「已完成驗證，繼續重試」即可繼續載入。',
        ja: 'この外部アニメサイトで Cloudflare / ボット対策認証が発生しました。内蔵ブラウザで手動認証を完了してから「認証済み・再試行」を押してください。',
      ),
      AnimeSourceErrorCategory.upstreamSiteFault => FiraLocaleText.resolve(
        loc,
        en: 'This upstream anime site or route is down or unreachable (not a Fira Player issue). Please switch to another source or route and retry.',
        zhHans: '当前动漫源站或线路本身故障/无法访问（非 Fira Player 问题），请切换其他源或线路重试。',
        zhHant: '目前動漫來源站或線路本身故障／無法存取（非 Fira Player 問題），請切換其他來源或線路重試。',
        ja: 'この外部アニメサイトまたは回線自体に障害が発生しているか到達できません（Fira Player の不具合ではありません）。別のソースまたは回線に切り替えて再試行してください。',
      ),
      AnimeSourceErrorCategory.streamUnavailable => FiraLocaleText.resolve(
        loc,
        en: 'This upstream anime site or route returned an empty or expired video stream (not a Fira Player issue). Please switch to another source or route and retry.',
        zhHans:
            '当前动漫源站或线路本身故障/无法访问（非 Fira Player 问题），该线路未返回有效视频地址或片源已过期，请切换其他源或线路重试。',
        zhHant:
            '目前動漫來源站或線路本身故障／無法存取（非 Fira Player 問題），該線路未回傳有效影片位址或片源已過期，請切換其他來源或線路重試。',
        ja: 'この外部アニメサイトまたは回線から有効な動画URLが返されないか期限切れです（Fira Player の不具合ではありません）。別のソースまたは回線に切り替えて再試行してください。',
      ),
    };
  }

  /// Concise technical reason tag shown as a pill (e.g. "HTTP 522 · 源站超时").
  String detailTag({Locale? locale, bool? isZh}) {
    final loc = _resolveLocale(locale, isZh);
    if (isCloudflare) {
      final code = httpStatus ?? 403;
      return FiraLocaleText.resolve(
        loc,
        en: 'Cloudflare Check ($code)',
        zhHans: 'Cloudflare 人机验证 ($code)',
        zhHant: 'Cloudflare 人機驗證 ($code)',
        ja: 'Cloudflare 認証 ($code)',
      );
    }
    return switch (technicalCode) {
      'TIMEOUT' => FiraLocaleText.resolve(
        loc,
        en: 'Source Timeout',
        zhHans: '源站响应超时',
        zhHant: '來源站回應逾時',
        ja: 'ソース応答タイムアウト',
      ),
      'DNS_FAILED' => FiraLocaleText.resolve(
        loc,
        en: 'DNS Lookup Failed',
        zhHans: '源站域名无法解析 (DNS)',
        zhHant: '來源站網域無法解析 (DNS)',
        ja: 'DNS 名前解決に失敗',
      ),
      'TLS_FAILED' => FiraLocaleText.resolve(
        loc,
        en: 'TLS / SSL Error',
        zhHans: '源站证书/TLS 握手失败',
        zhHant: '來源站憑證／TLS 交握失敗',
        ja: 'TLS / SSL 証明書エラー',
      ),
      'SOCKET_FAILED' => FiraLocaleText.resolve(
        loc,
        en: 'Connection Failed',
        zhHans: '源站连接被拒绝/中断',
        zhHant: '來源站連線遭拒／中斷',
        ja: 'ソースへの接続に失敗',
      ),
      'EMPTY_STREAM' => FiraLocaleText.resolve(
        loc,
        en: 'Empty / Expired Stream',
        zhHans: '片源地址为空或已过期',
        zhHant: '片源位址為空或已過期',
        ja: '動画URLが空または期限切れ',
      ),
      _ when httpStatus != null && httpStatus! >= 520 && httpStatus! <= 529 =>
        FiraLocaleText.resolve(
          loc,
          en: 'HTTP $httpStatus · Origin Down',
          zhHans: 'HTTP $httpStatus · 对方源站宕机/超时',
          zhHant: 'HTTP $httpStatus · 對方來源站異常／逾時',
          ja: 'HTTP $httpStatus · オリジン障害',
        ),
      _ when httpStatus != null && httpStatus! >= 500 => FiraLocaleText.resolve(
        loc,
        en: 'HTTP $httpStatus · Server Error',
        zhHans: 'HTTP $httpStatus · 对方服务器故障',
        zhHant: 'HTTP $httpStatus · 對方伺服器故障',
        ja: 'HTTP $httpStatus · サーバーエラー',
      ),
      _ when httpStatus == 404 || httpStatus == 410 => FiraLocaleText.resolve(
        loc,
        en: 'HTTP $httpStatus · Not Found',
        zhHans: 'HTTP $httpStatus · 页面或片源已失效',
        zhHant: 'HTTP $httpStatus · 頁面或片源已失效',
        ja: 'HTTP $httpStatus · ページが見つかりません',
      ),
      _ when httpStatus != null => 'HTTP $httpStatus',
      _ => FiraLocaleText.resolve(
        loc,
        en: 'Upstream Site Error',
        zhHans: '源站异常（非本软件问题）',
        zhHant: '來源站異常（非本軟體問題）',
        ja: '外部サイトエラー',
      ),
    };
  }

  /// Compact 1-line label for collapsed source rows across 4 locales.
  String compactRowLabel({Locale? locale, bool? isZh}) {
    final loc = _resolveLocale(locale, isZh);
    if (isCloudflare) {
      final code = httpStatus ?? 403;
      return FiraLocaleText.resolve(
        loc,
        en: 'Human verification needed ($code)',
        zhHans: '需人机验证 (HTTP $code) · 点击打开内置浏览器',
        zhHant: '需人機驗證 (HTTP $code) · 點擊開啟內建瀏覽器',
        ja: '人間認証が必要 (HTTP $code) · 内蔵ブラウザで確認',
      );
    }
    final tag = detailTag(locale: loc);
    return FiraLocaleText.resolve(
      loc,
      en: '$tag · Upstream source issue',
      zhHans: '$tag · 对方源站问题（非 Fira Player 问题）',
      zhHant: '$tag · 對方來源站問題（非 Fira Player 問題）',
      ja: '$tag · 外部ソース側の問題',
    );
  }
}

/// Actionable Fira-styled error attribution card for Anime search, detail, and
/// playback failure states.
class AnimeSourceErrorCard extends StatelessWidget {
  const AnimeSourceErrorCard({
    super.key,
    required this.diagnostic,
    this.onVerifyInBuiltInBrowser,
    this.onSwitchSource,
    this.onCheckInBuiltInBrowser,
    this.onRetry,
    this.autoPromptEnabled,
    this.onToggleAutoPrompt,
    this.compact = false,
  });

  final AnimeSourceDiagnostic diagnostic;
  final VoidCallback? onVerifyInBuiltInBrowser;
  final VoidCallback? onSwitchSource;
  final VoidCallback? onCheckInBuiltInBrowser;
  final VoidCallback? onRetry;
  final bool? autoPromptEnabled;
  final ValueChanged<bool>? onToggleAutoPrompt;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isCf = diagnostic.isCloudflare;
    final accentColor = isCf ? colors.warning : colors.danger;

    return Container(
      key: Key(
        isCf ? 'anime_cf_error_card' : 'anime_upstream_fault_error_card',
      ),
      padding: EdgeInsets.all(compact ? FiraSpacing.md : FiraSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(FiraRadius.lg),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.45),
          width: 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(FiraRadius.md),
                ),
                child: Icon(
                  isCf
                      ? Icons.verified_user_outlined
                      : Icons.cloud_off_rounded,
                  size: 20,
                  color: accentColor,
                ),
              ),
              const SizedBox(width: FiraSpacing.md),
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
                          diagnostic.title(locale: locale),
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        TechBadge(
                          label: diagnostic.detailTag(locale: locale),
                          tone: isCf ? TechBadgeTone.gold : TechBadgeTone.flame,
                        ),
                        if (diagnostic.sourceName != null &&
                            diagnostic.sourceName!.isNotEmpty)
                          TechBadge(
                            label: diagnostic.sourceName!,
                            tone: TechBadgeTone.neutral,
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      diagnostic.message(locale: locale),
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (isCf &&
              autoPromptEnabled != null &&
              onToggleAutoPrompt != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            InkWell(
              borderRadius: BorderRadius.circular(FiraRadius.sm),
              onTap: () => onToggleAutoPrompt!(!autoPromptEnabled!),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: Checkbox(
                        key: const Key('anime_cf_auto_prompt_checkbox'),
                        value: autoPromptEnabled,
                        onChanged: (v) {
                          if (v != null) onToggleAutoPrompt!(v);
                        },
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.xs),
                    Flexible(
                      child: Text(
                        FiraLocaleText.resolve(
                          locale,
                          en: 'Auto-open built-in browser on Cloudflare check',
                          zhHans: '遇到人机验证时自动弹出内置浏览器',
                          zhHant: '遇到人機驗證時自動彈出內建瀏覽器',
                          ja: 'Cloudflare 認証時に内蔵ブラウザを自動で開く',
                        ),
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            children: [
              if (isCf && onVerifyInBuiltInBrowser != null)
                FilledButton.icon(
                  key: const Key('anime_cf_open_browser_btn'),
                  onPressed: onVerifyInBuiltInBrowser,
                  icon: const Icon(Icons.verified_user_rounded, size: 17),
                  label: Text(
                    FiraLocaleText.resolve(
                      locale,
                      en: 'Open Built-in Browser to Verify',
                      zhHans: '打开内置浏览器完成验证',
                      zhHant: '開啟內建瀏覽器完成驗證',
                      ja: '内蔵ブラウザを開いて認証',
                    ),
                  ),
                ),
              if (!isCf && onSwitchSource != null)
                FilledButton.icon(
                  key: const Key('anime_error_switch_source_btn'),
                  onPressed: onSwitchSource,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                  label: Text(
                    FiraLocaleText.resolve(
                      locale,
                      en: 'Switch Source',
                      zhHans: '切换其他源',
                      zhHant: '切換其他來源',
                      ja: '別のソースに切替',
                    ),
                  ),
                )
              else if (isCf && onSwitchSource != null)
                OutlinedButton.icon(
                  key: const Key('anime_error_switch_source_btn'),
                  onPressed: onSwitchSource,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                  label: Text(
                    FiraLocaleText.resolve(
                      locale,
                      en: 'Switch Source',
                      zhHans: '切换其他源',
                      zhHant: '切換其他來源',
                      ja: '別のソースに切替',
                    ),
                  ),
                ),
              if (!isCf && onCheckInBuiltInBrowser != null)
                OutlinedButton.icon(
                  key: const Key('anime_error_check_browser_btn'),
                  onPressed: onCheckInBuiltInBrowser,
                  icon: const Icon(Icons.public_rounded, size: 17),
                  label: Text(
                    FiraLocaleText.resolve(
                      locale,
                      en: 'Check in Built-in Browser',
                      zhHans: '在内置浏览器打开检查',
                      zhHant: '在內建瀏覽器開啟檢查',
                      ja: '内蔵ブラウザで確認',
                    ),
                  ),
                ),
              if (onRetry != null)
                OutlinedButton.icon(
                  key: const Key('anime_error_retry_btn'),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: Text(
                    FiraLocaleText.resolve(
                      locale,
                      en: 'Retry',
                      zhHans: '重试',
                      zhHant: '重試',
                      ja: '再試行',
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
