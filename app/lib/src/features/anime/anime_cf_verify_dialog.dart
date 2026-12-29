// Interactive Built-in Browser Dialog for Online Anime (追番 / Kazumi):
// - Cloudflare human verification (STRICTLY user-completed: NEVER attempts to
//   automatically solve, click through, compute, or bypass Turnstile/CAPTCHA).
// - Upstream source reachability inspection ("在内置浏览器打开检查").
// - On Windows: embeds `webview_windows` (`WebviewController` + `getCookies`).
// - On Android/iOS/macOS: embeds `webview_flutter` (`WebViewController` +
//   `WebViewCookieManager.getCookies`).
// - On Linux/test fallback: shows clean fallback guidance with external
//   browser launch and optional manual session cookie entry.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'kazumi_models.dart';
import 'kazumi_ported_engine.dart';

/// Display mode for [AnimeCfVerifyDialog].
enum AnimeBrowserDialogMode {
  /// Triggered by a Cloudflare / anti-bot challenge; guides the user to
  /// manually complete the check and tap "已完成验证，继续重试".
  cloudflareVerify,

  /// Triggered by an upstream site/source fault; lets the user inspect whether
  /// the upstream anime site actually opens in a real browser.
  inspectSite,
}

/// Origin-scoped session data returned after the user finishes verifying in
/// the interactive built-in browser.
@immutable
class AnimeCfVerifyResult {
  const AnimeCfVerifyResult({
    required this.targetUrl,
    required this.finalUrl,
    required this.cookieHeader,
    this.userAgent,
    this.verified = true,
  });

  final String targetUrl;
  final String finalUrl;
  final String cookieHeader;
  final String? userAgent;
  final bool verified;

  String get origin => normalizeAnimeOrigin(
    finalUrl.isNotEmpty ? finalUrl : targetUrl,
  );

  bool get hasCookies => cookieHeader.trim().isNotEmpty;
}

/// Signature for launching the interactive built-in browser dialog (overrideable
/// in widget tests via [animeCfVerifyLauncherProvider]).
typedef AnimeCfVerifyLauncher =
    Future<AnimeCfVerifyResult?> Function(
      BuildContext context, {
      required String url,
      String? sourceName,
      AnimeBrowserDialogMode mode,
      String? diagnosticSummary,
    });

/// Riverpod provider for launching the built-in browser verification dialog.
final animeCfVerifyLauncherProvider = Provider<AnimeCfVerifyLauncher>(
  (_) => showAnimeCfVerifyDialog,
);

/// Controls whether Online Anime detail/playback automatically prompts the
/// interactive built-in browser when a Cloudflare human check is detected.
class AnimeAutoPromptCfVerifyNotifier extends Notifier<bool> {
  @override
  bool build() => !Platform.environment.containsKey('FLUTTER_TEST');

  void setEnabled(bool enabled) => state = enabled;
}

final animeAutoPromptCfVerifyProvider =
    NotifierProvider<AnimeAutoPromptCfVerifyNotifier, bool>(
      AnimeAutoPromptCfVerifyNotifier.new,
    );

/// Merges two HTTP `Cookie` header strings (`name=val; name2=val2`) cleanly,
/// deduplicating cookie names (later values override earlier ones).
String mergeAnimeCookieHeaders(String primary, String secondary) {
  final map = <String, String>{};
  void ingest(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return;
    for (final part in cleaned.split(';')) {
      final token = part.trim();
      if (token.isEmpty) continue;
      final eq = token.indexOf('=');
      if (eq <= 0) continue;
      final name = token.substring(0, eq).trim();
      final val = token.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      map[name] = val;
    }
  }

  ingest(secondary);
  ingest(primary);
  return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// Normalizes a JS `runJavaScriptReturningResult` / `executeScript` string
/// result (strips surrounding JSON quotes when returned as a JSON string).
String normalizeJsStringResult(Object? raw) {
  if (raw == null) return '';
  var text = raw.toString().trim();
  if (text == 'null' || text == 'undefined') return '';
  if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
    text = text.substring(1, text.length - 1);
  }
  return text.replaceAll(r'\"', '"').trim();
}

/// Opens the visible interactive built-in browser dialog so the user can
/// manually complete Cloudflare verification or inspect an upstream anime site.
Future<AnimeCfVerifyResult?> showAnimeCfVerifyDialog(
  BuildContext context, {
  required String url,
  String? sourceName,
  AnimeBrowserDialogMode mode = AnimeBrowserDialogMode.cloudflareVerify,
  String? diagnosticSummary,
  Future<AnimeCfVerifyResult?> Function(String currentUrl)?
  collectSessionOverride,
  Widget? previewBodyOverride,
}) {
  return showDialog<AnimeCfVerifyResult?>(
    context: context,
    barrierDismissible: true,
    builder: (_) => AnimeCfVerifyDialog(
      url: url,
      sourceName: sourceName,
      mode: mode,
      diagnosticSummary: diagnosticSummary,
      collectSessionOverride: collectSessionOverride,
      previewBodyOverride: previewBodyOverride,
    ),
  );
}

class AnimeCfVerifyDialog extends StatefulWidget {
  const AnimeCfVerifyDialog({
    super.key,
    required this.url,
    this.sourceName,
    this.mode = AnimeBrowserDialogMode.cloudflareVerify,
    this.diagnosticSummary,
    this.collectSessionOverride,
    this.previewBodyOverride,
  });

  final String url;
  final String? sourceName;
  final AnimeBrowserDialogMode mode;
  final String? diagnosticSummary;
  final Future<AnimeCfVerifyResult?> Function(String currentUrl)?
  collectSessionOverride;
  final Widget? previewBodyOverride;

  @override
  State<AnimeCfVerifyDialog> createState() => _AnimeCfVerifyDialogState();
}

class _AnimeCfVerifyDialogState extends State<AnimeCfVerifyDialog> {
  static const String _kVerifyDesktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';
  static const String _kWebViewMemoryArgs =
      '--js-flags=--max-old-space-size=256';

  final List<StreamSubscription<dynamic>> _winSubs = [];
  final TextEditingController _manualCookieCtrl = TextEditingController();

  WebviewController? _winController;
  WebViewController? _mobileController;

  bool _initializing = false;
  bool _webViewReady = false;
  bool _webViewInitFailed = false;
  bool _collecting = false;
  bool _pageLoading = false;
  bool _showManualCookieBox = false;
  String _currentUrl = '';
  String _pageTitle = '';
  String? _browserLoadError;

  static bool get _isFlutterTest =>
      Platform.environment.containsKey('FLUTTER_TEST');

  static bool get _useWindowsWebView =>
      !kIsWeb && Platform.isWindows && !_isFlutterTest;

  static bool get _useMobileWebView =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
      !_isFlutterTest;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.url.trim();
    if (widget.previewBodyOverride == null && isValidKazumiHttpUrl(_currentUrl)) {
      if (_useWindowsWebView) {
        unawaited(_initWindowsWebView());
      } else if (_useMobileWebView) {
        unawaited(_initMobileWebView());
      }
    }
  }

  @override
  void dispose() {
    for (final s in _winSubs) {
      unawaited(s.cancel());
    }
    _winSubs.clear();
    final win = _winController;
    _winController = null;
    if (win != null) {
      unawaited(win.dispose().catchError((_) {}));
    }
    final mob = _mobileController;
    _mobileController = null;
    if (mob != null) {
      unawaited(mob.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
    }
    _manualCookieCtrl.dispose();
    super.dispose();
  }

  Future<void> _initWindowsWebView() async {
    setState(() {
      _initializing = true;
      _webViewInitFailed = false;
      _browserLoadError = null;
    });
    try {
      await WebviewController.initializeEnvironment(
        additionalArguments: _kWebViewMemoryArgs,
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
      await ctrl.setUserAgent(_kVerifyDesktopUa);
      _winSubs.addAll([
        ctrl.url.listen((u) {
          final clean = u.trim();
          if (!mounted || clean.isEmpty || clean == 'about:blank') return;
          setState(() {
            _currentUrl = clean;
          });
        }),
        ctrl.title.listen((t) {
          if (!mounted || t.trim().isEmpty) return;
          setState(() => _pageTitle = t.trim());
        }),
        ctrl.loadingState.listen((st) {
          if (!mounted) return;
          setState(() {
            _pageLoading = st == LoadingState.loading;
            if (st == LoadingState.navigationCompleted) {
              _browserLoadError = null;
            }
          });
        }),
        ctrl.onLoadError.listen((err) {
          if (!mounted) return;
          setState(() {
            _pageLoading = false;
            _browserLoadError = err.name;
          });
        }),
      ]);
      await ctrl.loadUrl(_currentUrl);
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _winController = ctrl;
        _webViewReady = true;
        _initializing = false;
      });
    } catch (_) {
      try {
        await ctrl.dispose();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _initializing = false;
          _webViewInitFailed = true;
        });
      }
    }
  }

  Future<void> _initMobileWebView() async {
    setState(() {
      _initializing = true;
      _webViewInitFailed = false;
      _browserLoadError = null;
    });
    try {
      final ctrl = WebViewController();
      await ctrl.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (Platform.isMacOS) {
        await ctrl.setUserAgent(_kVerifyDesktopUa);
      }
      await ctrl.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest req) {
            final target = req.url.trim();
            if (target.isEmpty || target == 'about:blank') {
              return NavigationDecision.navigate;
            }
            if (!isValidKazumiHttpUrl(target)) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (String url) {
            if (!mounted) return;
            setState(() {
              _pageLoading = true;
              _browserLoadError = null;
              if (url.isNotEmpty && url != 'about:blank') {
                _currentUrl = url;
              }
            });
          },
          onPageFinished: (String url) async {
            if (!mounted) return;
            String title = _pageTitle;
            try {
              final t = await ctrl.getTitle();
              if (t != null && t.trim().isNotEmpty) title = t.trim();
            } catch (_) {}
            if (!mounted) return;
            setState(() {
              _pageLoading = false;
              _pageTitle = title;
              if (url.isNotEmpty && url != 'about:blank') {
                _currentUrl = url;
              }
            });
          },
          onWebResourceError: (WebResourceError error) {
            if (!mounted || error.isForMainFrame == false) return;
            setState(() {
              _pageLoading = false;
              _browserLoadError = error.description.isNotEmpty
                  ? error.description
                  : 'ERR_${error.errorCode}';
            });
          },
        ),
      );
      await ctrl.loadRequest(Uri.parse(_currentUrl));
      if (!mounted) return;
      setState(() {
        _mobileController = ctrl;
        _webViewReady = true;
        _initializing = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _webViewInitFailed = true;
        });
      }
    }
  }

  Future<void> _goBack() async {
    final win = _winController;
    if (win != null) {
      try {
        await win.goBack();
      } catch (_) {}
      return;
    }
    final mob = _mobileController;
    if (mob != null) {
      try {
        if (await mob.canGoBack()) {
          await mob.goBack();
        }
      } catch (_) {}
    }
  }

  Future<void> _reload() async {
    setState(() => _browserLoadError = null);
    final win = _winController;
    if (win != null) {
      try {
        await win.reload();
      } catch (_) {}
      return;
    }
    final mob = _mobileController;
    if (mob != null) {
      try {
        await mob.reload();
      } catch (_) {}
    }
  }

  Future<void> _confirmVerifiedAndReturn() async {
    if (_collecting) return;
    setState(() => _collecting = true);
    try {
      if (widget.collectSessionOverride != null) {
        final overrideRes = await widget.collectSessionOverride!(_currentUrl);
        if (mounted) Navigator.of(context).pop(overrideRes);
        return;
      }

      var cookieHeader = _manualCookieCtrl.text.trim();
      String? userAgent;

      final win = _winController;
      if (win != null && _webViewReady) {
        // Read native WebView2 cookies (includes HttpOnly cookies such as cf_clearance).
        try {
          final currentCookies = await win.getCookies(_currentUrl) ?? '';
          cookieHeader = mergeAnimeCookieHeaders(currentCookies, cookieHeader);
        } catch (_) {}
        if (_currentUrl != widget.url) {
          try {
            final targetCookies = await win.getCookies(widget.url) ?? '';
            cookieHeader = mergeAnimeCookieHeaders(cookieHeader, targetCookies);
          } catch (_) {}
        }
        try {
          final jsCookie = normalizeJsStringResult(
            await win.executeScript('document.cookie'),
          );
          cookieHeader = mergeAnimeCookieHeaders(cookieHeader, jsCookie);
        } catch (_) {}
        try {
          final jsUa = normalizeJsStringResult(
            await win.executeScript('navigator.userAgent'),
          );
          userAgent = jsUa.isNotEmpty ? jsUa : _kVerifyDesktopUa;
        } catch (_) {
          userAgent = _kVerifyDesktopUa;
        }
      }

      final mob = _mobileController;
      if (mob != null && _webViewReady) {
        final cookieManager = WebViewCookieManager();
        for (final rawUrl in <String>{_currentUrl, widget.url}) {
          final uri = Uri.tryParse(rawUrl);
          if (uri == null || !isValidKazumiHttpUrl(rawUrl)) continue;
          try {
            final nativeCookies = await cookieManager.getCookies(domain: uri);
            if (nativeCookies.isNotEmpty) {
              final joined = nativeCookies
                  .map((c) => '${c.name}=${c.value}')
                  .join('; ');
              cookieHeader = mergeAnimeCookieHeaders(joined, cookieHeader);
            }
          } catch (_) {}
        }
        try {
          final jsCookie = normalizeJsStringResult(
            await mob.runJavaScriptReturningResult('document.cookie'),
          );
          cookieHeader = mergeAnimeCookieHeaders(cookieHeader, jsCookie);
        } catch (_) {}
        try {
          final ua = await mob.getUserAgent();
          if (ua != null && ua.trim().isNotEmpty) {
            userAgent = ua.trim();
          } else if (Platform.isMacOS) {
            userAgent = _kVerifyDesktopUa;
          }
        } catch (_) {
          if (Platform.isMacOS) {
            userAgent = _kVerifyDesktopUa;
          }
        }
      }

      final result = AnimeCfVerifyResult(
        targetUrl: widget.url,
        finalUrl: _currentUrl.isNotEmpty ? _currentUrl : widget.url,
        cookieHeader: cookieHeader,
        userAgent: userAgent,
        verified: true,
      );
      if (mounted) Navigator.of(context).pop(result);
    } finally {
      if (mounted) setState(() => _collecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isVerify = widget.mode == AnimeBrowserDialogMode.cloudflareVerify;
    final screen = MediaQuery.sizeOf(context);
    final dialogWidth = (screen.width * 0.92).clamp(320.0, 960.0);
    final dialogHeight = (screen.height * 0.86).clamp(420.0, 760.0);

    return Dialog(
      key: const Key('anime_cf_verify_dialog'),
      insetPadding: const EdgeInsets.all(FiraSpacing.md),
      backgroundColor: colors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.xl),
        side: BorderSide(color: colors.hairlineBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header toolbar
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.md,
                FiraSpacing.sm,
                FiraSpacing.sm,
                FiraSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    isVerify
                        ? Icons.verified_user_outlined
                        : Icons.public_rounded,
                    size: 20,
                    color: isVerify ? colors.warning : colors.accent,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                isVerify
                                    ? (zh
                                          ? '内置浏览器 · 人机验证'
                                          : 'Built-in Browser · Verification')
                                    : (zh
                                          ? '内置浏览器 · 源站检查'
                                          : 'Built-in Browser · Source Check'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (widget.sourceName != null &&
                                widget.sourceName!.isNotEmpty) ...[
                              const SizedBox(width: FiraSpacing.xs),
                              TechBadge(
                                label: widget.sourceName!,
                                tone: TechBadgeTone.cyan,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _pageTitle.isNotEmpty
                              ? '$_pageTitle · $_currentUrl'
                              : _currentUrl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_webViewReady) ...[
                    IconButton(
                      tooltip: zh ? '后退' : 'Back',
                      onPressed: _goBack,
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    ),
                    IconButton(
                      tooltip: zh ? '刷新' : 'Reload',
                      onPressed: _reload,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                    ),
                  ],
                  IconButton(
                    key: const Key('anime_cf_open_external_btn'),
                    tooltip: zh ? '在外部浏览器打开' : 'Open in external browser',
                    onPressed: () async {
                      final ok = await openExternalUrl(_currentUrl);
                      if (!ok) {
                        await Clipboard.setData(
                          ClipboardData(text: _currentUrl),
                        );
                      }
                    },
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  ),
                  IconButton(
                    key: const Key('anime_cf_close_btn'),
                    tooltip: zh ? '关闭' : 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),

            // Instructional / diagnostic banner
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.xs,
              ),
              color: (_browserLoadError != null ? colors.danger : colors.accent)
                  .withValues(alpha: 0.1),
              child: Row(
                children: [
                  Icon(
                    _browserLoadError != null
                        ? Icons.cloud_off_rounded
                        : Icons.info_outline_rounded,
                    size: 16,
                    color: _browserLoadError != null
                        ? colors.danger
                        : colors.accent,
                  ),
                  const SizedBox(width: FiraSpacing.xs),
                  Expanded(
                    child: Text(
                      _browserLoadError != null
                          ? (zh
                                ? '页面无法打开（$_browserLoadError）：这是对方动漫源站或线路本身故障/无法访问（非 Fira Player 问题），请关闭并切换其他源。'
                                : 'Page failed to load ($_browserLoadError): The upstream anime site is unreachable (not a Fira Player issue). Close and switch source.')
                          : (isVerify
                                ? (zh
                                      ? '请手动完成下方网页中的人机验证，看到正常页面后点击「已完成验证，继续重试」。若打不开则为对方源站故障（非 Fira Player 问题）。'
                                      : 'Complete the human verification check manually below, then tap "Verified, Retry". If the page cannot load, the upstream site is down (not a Fira Player issue).')
                                : (zh
                                      ? '正在内置浏览器中打开对方动漫源站。若此处同样无法打开，说明是对方网站或线路问题（非 Fira Player 问题），建议切换其他源。'
                                      : 'Checking the upstream anime site directly. If it also fails here, the upstream site or route is down (not a Fira Player issue).')),
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurface,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            if (_pageLoading || _initializing)
              const LinearProgressIndicator(minHeight: 2),

            // Main WebView or fallback viewport
            Expanded(
              child: _buildViewport(context, zh, colors, textTheme),
            ),

            Divider(height: 1, color: colors.hairlineBorder),

            // Bottom action bar
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.md,
                FiraSpacing.sm,
                FiraSpacing.md,
                FiraSpacing.sm,
              ),
              child: Row(
                children: [
                  TextButton(
                    key: const Key('anime_cf_cancel_btn'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(zh ? '取消 / 换其他源' : 'Cancel'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const Key('anime_cf_verify_confirm_btn'),
                    onPressed: _collecting ? null : _confirmVerifiedAndReturn,
                    icon: _collecting
                        ? const SizedBox.square(
                            dimension: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_outline_rounded, size: 18),
                    label: Text(
                      isVerify
                          ? (zh ? '已完成验证，继续重试' : 'Verified, Retry')
                          : (zh ? '使用此会话重试' : 'Retry with Session'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewport(
    BuildContext context,
    bool zh,
    FiraColors colors,
    TextTheme textTheme,
  ) {
    if (widget.previewBodyOverride != null) {
      return widget.previewBodyOverride!;
    }
    if (_winController != null && _webViewReady) {
      return Webview(_winController!);
    }
    if (_mobileController != null && _webViewReady) {
      return WebViewWidget(controller: _mobileController!);
    }
    if (_initializing) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: FiraSpacing.md),
            Text(
              zh ? '正在启动内置浏览器...' : 'Starting built-in browser...',
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    // Clean Linux / WebView-unavailable fallback guidance
    return SingleChildScrollView(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(FiraSpacing.md),
            decoration: BoxDecoration(
              color: colors.surfaceVariant.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(FiraRadius.md),
              border: Border.all(color: colors.hairlineBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _webViewInitFailed
                          ? Icons.warning_amber_rounded
                          : Icons.desktop_windows_outlined,
                      size: 20,
                      color: colors.warning,
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Text(
                        _webViewInitFailed
                            ? (zh
                                  ? '当前系统未能初始化内置 WebView 组件'
                                  : 'Embedded WebView could not be initialized')
                            : (zh
                                  ? '当前平台暂未启用内嵌 WebView，可使用外部浏览器完成验证或检查'
                                  : 'Embedded WebView is unavailable on this platform'),
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  zh
                      ? '请点击下方按钮在系统浏览器中打开该源站：若浏览器能打开并过人机验证，可粘贴 Cookie 后点「已完成验证，继续重试」；若系统浏览器同样打不开，则说明是对方动漫源站或线路本身故障（非 Fira Player 问题），建议直接切换其他源。'
                      : 'Open the source URL in your system browser to verify or check reachability. If your system browser cannot open it either, the upstream site is down (not a Fira Player issue)—switch to another source.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        final ok = await openExternalUrl(_currentUrl);
                        if (!ok) {
                          await Clipboard.setData(
                            ClipboardData(text: _currentUrl),
                          );
                        }
                      },
                      icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                      label: Text(zh ? '在外部浏览器打开' : 'Open in External Browser'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('anime_cf_toggle_manual_cookie_btn'),
                      onPressed: () => setState(
                        () => _showManualCookieBox = !_showManualCookieBox,
                      ),
                      icon: const Icon(Icons.cookie_outlined, size: 17),
                      label: Text(
                        zh ? '手动粘贴 Cookie（可选）' : 'Paste Cookie (Optional)',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_showManualCookieBox) ...[
            const SizedBox(height: FiraSpacing.md),
            TextField(
              key: const Key('anime_cf_manual_cookie_input'),
              controller: _manualCookieCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: zh
                    ? '会话 Cookie（例如 cf_clearance=...）'
                    : 'Session Cookie (e.g. cf_clearance=...)',
                hintText: 'cf_clearance=...; __cf_bm=...',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
