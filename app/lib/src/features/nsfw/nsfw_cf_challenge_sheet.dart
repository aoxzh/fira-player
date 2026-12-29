// User-Interactive Built-in Browser Sheet for Cloudflare / Anti-Bot Verification.
//
// STRICT SAFETY INVARIANT:
// - NEVER solves, clicks through, computes, or bypasses CAPTCHA / Turnstile
//   challenges programmatically.
// - Strictly displays a visible interactive WebView (`webview_windows` on
//   Windows, `webview_flutter` on Android/iOS/macOS) so the USER completes
//   human verification manually, then reads origin-scoped cookies
//   (`document.cookie`) and User-Agent ONLY after the user taps "Done, Retry".

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../theme/theme.dart';
import 'nsfw_http_client.dart';
import 'nsfw_l10n.dart';
import 'nsfw_surfsave_engine.dart';
import 'nsfw_surfsave_session.dart';
import 'nsfw_ux_l10n.dart';

/// Result returned when the user closes [showNsfwCfChallengeSheet].
@immutable
class NsfwCfVerificationResult {
  const NsfwCfVerificationResult({
    required this.completed,
    required this.originUrl,
    this.cookie,
    this.userAgent,
  });

  final bool completed;
  final String originUrl;
  final String? cookie;
  final String? userAgent;

  /// Applies captured session cookies & matching User-Agent strictly to the
  /// verified origin inside [jar].
  void applyToCookieJar(SurfSaveOriginCookieJar jar) {
    final target = originUrl.trim();
    if (target.isEmpty) return;
    if (cookie != null && cookie!.trim().isNotEmpty) {
      jar.mergeCookieForUrl(target, cookie!.trim());
    }
    if (userAgent != null && userAgent!.trim().isNotEmpty) {
      jar.setUserAgentForUrl(target, userAgent!.trim());
    }
  }
}

/// Optional test seam for rendering a stub interactive browser inside widget tests.
typedef NsfwCfWebViewBuilder = Widget Function(
  BuildContext context,
  String currentUrl,
  ValueChanged<String> onUrlChanged,
);

/// Optional test seam for reading cookies/UA when the user taps "Done, Retry".
typedef NsfwCfCookieReader = Future<({String? cookie, String? userAgent})>
    Function(String currentUrl);

/// Safely unquotes string values returned by WebView JS execution bridges
/// (`webview_windows` / `webview_flutter` often return JSON-encoded strings).
String? decodeWebViewJsString(Object? raw) {
  if (raw == null) return null;
  var text = raw.toString().trim();
  if (text.isEmpty || text == 'null' || text == 'undefined') return null;
  if (text.length >= 2 &&
      ((text.startsWith('"') && text.endsWith('"')) ||
          (text.startsWith("'") && text.endsWith("'")))) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is String) text = decoded.trim();
    } catch (_) {
      text = text.substring(1, text.length - 1).trim();
    }
  }
  return text.isEmpty ? null : text;
}

/// Formats native `webview_flutter` [WebViewCookie] entries (including
/// `HttpOnly` cookies such as `cf_clearance`) into an HTTP `Cookie` header.
String? formatMobileWebViewCookies(Iterable<WebViewCookie> cookies) {
  final pairs = <String, String>{};
  for (final c in cookies) {
    final name = c.name.trim();
    if (name.isEmpty) continue;
    pairs[name] = c.value.trim();
  }
  if (pairs.isEmpty) return null;
  return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// Merges multiple `Cookie` header strings (e.g. JS `document.cookie` followed
/// by native WebView cookie-manager results containing `HttpOnly`
/// `cf_clearance`), letting later authoritative sources override duplicate keys.
String? mergeWebViewCookieHeaders(Iterable<String?> headers) {
  final merged = <String, String>{};
  for (final raw in headers) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) continue;
    for (final segment in trimmed.split(';')) {
      final pair = segment.trim();
      if (pair.isEmpty) continue;
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final key = pair.substring(0, eq).trim();
      final val = pair.substring(eq + 1).trim();
      if (key.isNotEmpty) merged[key] = val;
    }
  }
  if (merged.isEmpty) return null;
  return merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// Opens a visible, user-interactive built-in browser modal so the user can
/// manually complete Cloudflare / anti-bot human verification and hand off
/// origin-scoped session cookies back to Fira Player.
Future<NsfwCfVerificationResult?> showNsfwCfChallengeSheet(
  BuildContext context, {
  required String url,
  String? sourceName,
  bool allowLan = false,
  String? initialUserAgent,
  NsfwCfWebViewBuilder? webViewBuilderOverride,
  NsfwCfCookieReader? cookieReaderOverride,
}) async {
  final cleanedUrl = url.trim();
  // Validate outbound URL with SSRF guard before loading in WebView.
  NsfwSsrfGuard.parseAndValidate(cleanedUrl, allowLan: allowLan);

  final width = MediaQuery.sizeOf(context).width;
  final height = MediaQuery.sizeOf(context).height;
  final useDialog = width >= 760;

  Widget body() => _NsfwCfChallengeBrowserBody(
    initialUrl: cleanedUrl,
    sourceName: sourceName,
    allowLan: allowLan,
    initialUserAgent: initialUserAgent,
    webViewBuilderOverride: webViewBuilderOverride,
    cookieReaderOverride: cookieReaderOverride,
  );

  if (useDialog) {
    return showDialog<NsfwCfVerificationResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(FiraSpacing.lg),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: (width * 0.84).clamp(540.0, 980.0),
          height: (height * 0.84).clamp(480.0, 760.0),
          child: body(),
        ),
      ),
    );
  }

  return showModalBottomSheet<NsfwCfVerificationResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    builder: (_) => SizedBox(height: height * 0.88, child: body()),
  );
}

class _NsfwCfChallengeBrowserBody extends StatefulWidget {
  const _NsfwCfChallengeBrowserBody({
    required this.initialUrl,
    required this.allowLan,
    this.sourceName,
    this.initialUserAgent,
    this.webViewBuilderOverride,
    this.cookieReaderOverride,
  });

  final String initialUrl;
  final String? sourceName;
  final bool allowLan;
  final String? initialUserAgent;
  final NsfwCfWebViewBuilder? webViewBuilderOverride;
  final NsfwCfCookieReader? cookieReaderOverride;

  @override
  State<_NsfwCfChallengeBrowserBody> createState() =>
      _NsfwCfChallengeBrowserBodyState();
}

class _NsfwCfChallengeBrowserBodyState
    extends State<_NsfwCfChallengeBrowserBody> {
  final TextEditingController _manualCookieCtrl = TextEditingController();
  final List<StreamSubscription<dynamic>> _winSubs = [];

  WebviewController? _winController;
  bool _winReady = false;
  WebViewController? _mobileController;
  bool _mobileReady = false;
  bool _initializing = false;
  bool _webviewUnavailable = false;
  bool _completing = false;

  late String _currentUrl;

  static bool get _isWindowsRuntime =>
      !kIsWeb &&
      Platform.isWindows &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  static bool get _isEmbeddedWebViewRuntime =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  static bool get _isMobileRuntime =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  String get _effectiveUserAgent {
    final custom = widget.initialUserAgent?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    return _isMobileRuntime
        ? SurfSaveMediaSniffer.mobileUserAgent
        : SurfSaveMediaSniffer.desktopUserAgent;
  }

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.initialUrl;
    if (widget.webViewBuilderOverride == null) {
      if (_isWindowsRuntime) {
        unawaited(_initWindowsWebView());
      } else if (_isEmbeddedWebViewRuntime) {
        unawaited(_initMobileWebView());
      } else {
        _webviewUnavailable = true;
      }
    }
  }

  @override
  void dispose() {
    _manualCookieCtrl.dispose();
    for (final s in _winSubs) {
      unawaited(s.cancel());
    }
    _winSubs.clear();
    final win = _winController;
    _winController = null;
    if (win != null) {
      unawaited(win.dispose().catchError((_) {}));
    }
    final mobile = _mobileController;
    _mobileController = null;
    if (mobile != null) {
      unawaited(mobile.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
    }
    super.dispose();
  }

  Future<void> _initWindowsWebView() async {
    setState(() => _initializing = true);
    try {
      await WebviewController.initializeEnvironment(
        additionalArguments: '--js-flags=--max-old-space-size=256',
      );
    } catch (_) {}
    final ctrl = WebviewController();
    try {
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      await ctrl.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await ctrl.setUserAgent(_effectiveUserAgent);
      _winSubs.add(
        ctrl.url.listen((u) {
          final clean = u.trim();
          if (mounted &&
              clean.isNotEmpty &&
              clean.toLowerCase() != 'about:blank') {
            setState(() => _currentUrl = clean);
          }
        }),
      );
      await ctrl.loadUrl(widget.initialUrl);
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _winController = ctrl;
        _winReady = true;
        _initializing = false;
      });
    } catch (_) {
      try {
        await ctrl.dispose();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _initializing = false;
          _webviewUnavailable = true;
        });
      }
    }
  }

  Future<void> _initMobileWebView() async {
    setState(() => _initializing = true);
    try {
      final ctrl = WebViewController();
      await ctrl.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!Platform.isMacOS) {
        await ctrl.setBackgroundColor(FiraPalette.oledBackground);
      }
      await ctrl.setUserAgent(_effectiveUserAgent);
      await ctrl.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            final u = req.url.trim();
            if (u.isEmpty || u.toLowerCase() == 'about:blank') {
              return NavigationDecision.navigate;
            }
            try {
              NsfwSsrfGuard.parseAndValidate(u, allowLan: widget.allowLan);
              return NavigationDecision.navigate;
            } catch (_) {
              return NavigationDecision.prevent;
            }
          },
          onPageStarted: (u) {
            final clean = u.trim();
            if (mounted && clean.isNotEmpty) {
              setState(() => _currentUrl = clean);
            }
          },
          onUrlChange: (c) {
            final clean = c.url?.trim() ?? '';
            if (mounted && clean.isNotEmpty) {
              setState(() => _currentUrl = clean);
            }
          },
        ),
      );
      await ctrl.loadRequest(Uri.parse(widget.initialUrl));
      if (!mounted) return;
      setState(() {
        _mobileController = ctrl;
        _mobileReady = true;
        _initializing = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _webviewUnavailable = true;
        });
      }
    }
  }

  Future<void> _reload() async {
    if (_winController != null) {
      await _winController!.reload().catchError((_) {});
    } else if (_mobileController != null) {
      await _mobileController!.reload().catchError((_) {});
    }
  }

  Future<void> _finishAndCaptureSession() async {
    if (_completing) return;
    setState(() => _completing = true);
    String? cookie;
    String? ua = _effectiveUserAgent;
    final effectiveUrl = _currentUrl.trim().isNotEmpty
        ? _currentUrl.trim()
        : widget.initialUrl.trim();
    final targetUrls = <String>[
      if (effectiveUrl.isNotEmpty) effectiveUrl,
      if (widget.initialUrl.trim().isNotEmpty &&
          widget.initialUrl.trim() != effectiveUrl)
        widget.initialUrl.trim(),
    ];
    try {
      if (widget.cookieReaderOverride != null) {
        final read = await widget.cookieReaderOverride!(effectiveUrl);
        cookie = read.cookie;
        if (read.userAgent != null && read.userAgent!.trim().isNotEmpty) {
          ua = read.userAgent!.trim();
        }
      } else if (_winReady && _winController != null) {
        final jsRawCookie = await _winController!
            .executeScript('document.cookie')
            .catchError((_) => null);
        // Capture HttpOnly cookies (e.g. Cloudflare `cf_clearance`) via native
        // WebView2 CookieManager, merging on top of `document.cookie`.
        final nativeHeaders = <String?>[];
        for (final target in targetUrls) {
          final raw = await _winController!
              .getCookies(target)
              .catchError((_) => null);
          nativeHeaders.add(raw);
        }
        cookie = mergeWebViewCookieHeaders([
          decodeWebViewJsString(jsRawCookie),
          ...nativeHeaders,
        ]);
        final rawUa = await _winController!
            .executeScript('navigator.userAgent')
            .catchError((_) => null);
        ua = decodeWebViewJsString(rawUa) ?? ua;
      } else if (_mobileReady && _mobileController != null) {
        final jsRawCookie = await _mobileController!
            .runJavaScriptReturningResult('document.cookie')
            .catchError((_) => '');
        // Capture HttpOnly cookies (e.g. Cloudflare `cf_clearance`) via native
        // Android/iOS WebViewCookieManager, merging on top of `document.cookie`.
        final cookieManager = WebViewCookieManager();
        final nativeHeaders = <String?>[];
        for (final target in targetUrls) {
          final uri = Uri.tryParse(target);
          if (uri == null || !uri.hasScheme) continue;
          final list = await cookieManager
              .getCookies(domain: uri)
              .catchError((_) => const <WebViewCookie>[]);
          nativeHeaders.add(formatMobileWebViewCookies(list));
        }
        cookie = mergeWebViewCookieHeaders([
          decodeWebViewJsString(jsRawCookie),
          ...nativeHeaders,
        ]);
        final rawUa = await _mobileController!
            .runJavaScriptReturningResult('navigator.userAgent')
            .catchError((_) => '');
        ua = decodeWebViewJsString(rawUa) ?? ua;
      } else {
        final pasted = _manualCookieCtrl.text.trim();
        if (pasted.isNotEmpty) cookie = pasted;
      }
    } catch (_) {}

    if (!mounted) return;
    Navigator.of(context).pop(
      NsfwCfVerificationResult(
        completed: true,
        originUrl: effectiveUrl,
        cookie: cookie,
        userAgent: ua,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ux = NsfwUxL10n.of(context);
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      key: const Key('nsfw_cf_challenge_sheet'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.md,
              FiraSpacing.md,
              FiraSpacing.sm,
              FiraSpacing.xs,
            ),
            child: Row(
              children: [
                Icon(Icons.verified_user_outlined, size: 20, color: colors.accent),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.sourceName != null &&
                                widget.sourceName!.trim().isNotEmpty
                            ? '${ux.cfSheetTitle} · ${widget.sourceName}'
                            : ux.cfSheetTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        _currentUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_winReady || _mobileReady)
                  IconButton(
                    tooltip: ux.cfReloadTooltip,
                    onPressed: () => unawaited(_reload()),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
                IconButton(
                  tooltip: nl.close,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 19),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.xs,
            ),
            child: FiraSurfaceCard(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: colors.accent,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      ux.cfSheetGuidance,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.md,
                FiraSpacing.xs,
                FiraSpacing.md,
                FiraSpacing.sm,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.md),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceElevated,
                    borderRadius: BorderRadius.circular(FiraRadius.md),
                    border: Border.all(color: colors.hairlineBorder),
                  ),
                  child: _buildViewport(context, ux),
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.md,
              FiraSpacing.sm,
              FiraSpacing.md,
              FiraSpacing.md,
            ),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: colors.hairlineBorder)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: const Key('nsfw_cf_cancel_btn'),
                  onPressed: _completing
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: Text(nl.cancel),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton.icon(
                  key: const Key('nsfw_cf_done_retry_btn'),
                  onPressed: _completing
                      ? null
                      : () => unawaited(_finishAndCaptureSession()),
                  icon: _completing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: Text(ux.cfDoneRetryBtn),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewport(BuildContext context, NsfwUxL10n ux) {
    if (widget.webViewBuilderOverride != null) {
      return widget.webViewBuilderOverride!(context, _currentUrl, (next) {
        if (mounted && next.trim().isNotEmpty) {
          setState(() => _currentUrl = next.trim());
        }
      });
    }
    if (_initializing) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_winReady && _winController != null) {
      return Webview(_winController!);
    }
    if (_mobileReady && _mobileController != null) {
      return WebViewWidget(controller: _mobileController!);
    }
    // Clean fallback for Linux / headless environments
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      key: const Key('nsfw_cf_fallback_view'),
      padding: const EdgeInsets.all(FiraSpacing.lg),
      children: [
        Icon(Icons.public_outlined, size: 32, color: colors.onSurfaceVariant),
        const SizedBox(height: FiraSpacing.sm),
        Text(
          ux.cfFallbackTitle,
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: FiraSpacing.xs),
        Text(
          ux.cfFallbackBody,
          style: textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.5,
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                _currentUrl,
                style: textTheme.labelMedium?.copyWith(color: colors.accent),
              ),
            ),
            const SizedBox(width: FiraSpacing.sm),
            OutlinedButton.icon(
              key: const Key('nsfw_cf_copy_url_btn'),
              onPressed: () {
                unawaited(Clipboard.setData(ClipboardData(text: _currentUrl)));
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(content: Text(ux.cfUrlCopiedSnack)),
                );
              },
              icon: const Icon(Icons.copy_rounded, size: 15),
              label: Text(ux.cfCopyUrlBtn),
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.md),
        TextField(
          key: const Key('nsfw_cf_manual_cookie_field'),
          controller: _manualCookieCtrl,
          maxLines: 2,
          decoration: InputDecoration(
            hintText: ux.cfManualCookieHint,
            isDense: true,
          ),
        ),
        if (_webviewUnavailable) const SizedBox(height: FiraSpacing.xs),
      ],
    );
  }
}
