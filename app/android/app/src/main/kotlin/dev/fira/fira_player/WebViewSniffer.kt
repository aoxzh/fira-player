package dev.fira.fira_player

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import java.io.ByteArrayInputStream
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Clean-room MPL-2.0 offscreen Android WebView video stream sniffer for Kazumi
 * `useWebview: true` rules. Loads an episode page in a detached 1x1 invisible
 * WebView with custom `User-Agent`/`Referer`, blocks ad/tracker requests when
 * [adBlocker] is enabled, intercepts `.m3u8`/`.mp4`/`.flv`/`.mkv`/HLS requests
 * across the main frame and ALL nested iframes, injects a lightweight JS hook
 * observing `<video>`, `fetch`, and `XMLHttpRequest`, and cleanly destroys the
 * WebView once a stream is found or [timeoutMs] expires.
 */
class WebViewSniffer(private val activity: Activity) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeWebView: WebView? = null
    private var activeContainer: FrameLayout? = null
    private var timeoutRunnable: Runnable? = null
    private var activeCancelCallback: (() -> Unit)? = null

    /** Captured stream metadata (also preserves the winning request's Referer/UA). */
    @Volatile
    var lastSniffedReferer: String? = null
        private set

    @Volatile
    var lastSniffedUserAgent: String? = null
        private set

    companion object {
        private val AD_HOST_KEYWORDS = listOf(
            "doubleclick.net",
            "googlesyndication.com",
            "google-analytics.com",
            "googletagmanager.com",
            "adservice.google",
            "popads.net",
            "exoclick.com",
            "juicyads.com",
            "propellerads.com",
            "adnxs.com",
            "taboola.com",
            "outbrain.com",
            "mgid.com",
            "criteo.com",
            "pubmatic.com",
            "adsterra.com",
            "clickadu.com",
            "hilltopads.net",
            "trafficjunky.net",
            "admarvel.com",
            "baidustatic.com",
            "pos.baidu.com",
            "cnzz.com",
            "umeng.com",
        )

        private val AD_PATH_KEYWORDS = listOf(
            "/ads/",
            "/adserver/",
            "/ad_video",
            "preroll",
            "banner_ad",
            "vast.xml",
            "vpaid",
        )

        private val VIDEO_EXT_REGEX = Regex(
            pattern = """\.(m3u8|mp4|flv|mkv|mpd|webm)(\?|$|#)""",
            option = RegexOption.IGNORE_CASE,
        )

        private val NON_VIDEO_EXT_REGEX = Regex(
            pattern = """\.(js|css|png|jpg|jpeg|gif|webp|svg|ico|woff|woff2|ttf|otf|html|htm)(\?|$|#)""",
            option = RegexOption.IGNORE_CASE,
        )

        private const val JS_STREAM_HOOK = """
(function() {
  if (window.__firaSniffHooked) return;
  window.__firaSniffHooked = true;
  function report(u) {
    try {
      if (typeof u === 'string' && u.length > 8 && window.FiraSnifferBridge) {
        window.FiraSnifferBridge.onCandidateUrl(u, document.referrer || location.href);
      }
    } catch (_) {}
  }
  function reportDirect(u) {
    try {
      if (typeof u === 'string' && u.indexOf('http') === 0 && window.FiraSnifferBridge) {
        window.FiraSnifferBridge.onDirectM3u8Url(u, document.referrer || location.href);
      }
    } catch (_) {}
  }
  function scanVideos() {
    try {
      var els = document.querySelectorAll('video, video source, source');
      for (var i = 0; i < els.length; i++) {
        var src = els[i].currentSrc || els[i].src || els[i].getAttribute('src') || '';
        if (src && src.indexOf('blob:') !== 0) report(src);
      }
    } catch (_) {}
  }
  try {
    var origFetch = window.fetch;
    if (origFetch) {
      window.fetch = function(input) {
        try { report(typeof input === 'string' ? input : (input && input.url) || ''); } catch (_) {}
        return origFetch.apply(this, arguments);
      };
    }
  } catch (_) {}
  // Kazumi BlobParser hook: inspect Response.prototype.text() for #EXTM3U playlists
  // (catches obfuscated/extensionless HLS endpoints used by modern anime players).
  try {
    var origRespText = window.Response && window.Response.prototype.text;
    if (origRespText) {
      window.Response.prototype.text = function() {
        var self = this;
        return origRespText.call(this).then(function(text) {
          try {
            if (typeof text === 'string' && text.trim().indexOf('#EXTM3U') === 0 && self.url) {
              reportDirect(self.url);
            }
          } catch (_) {}
          return text;
        });
      };
    }
  } catch (_) {}
  try {
    var origOpen = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function(method, url) {
      try {
        var targetUrl = String(url || '');
        report(targetUrl);
        this.addEventListener('load', function() {
          try {
            var content = this.responseText;
            if (typeof content === 'string' && content.trim().indexOf('#EXTM3U') === 0) {
              reportDirect(this.responseURL || targetUrl);
            }
          } catch (_) {}
        });
      } catch (_) {}
      return origOpen.apply(this, arguments);
    };
  } catch (_) {}
  try {
    if (window.MutationObserver && document.documentElement) {
      var obs = new MutationObserver(function() { scanVideos(); });
      obs.observe(document.documentElement, {
        childList: true, subtree: true, attributes: true, attributeFilter: ['src']
      });
    }
  } catch (_) {}
  scanVideos();
  setTimeout(scanVideos, 800);
  setTimeout(scanVideos, 2200);
})();
"""

        fun isBlockedAdUrl(url: String): Boolean {
            val lower = url.lowercase(Locale.ROOT)
            if (AD_HOST_KEYWORDS.any { lower.contains(it) }) return true
            if (AD_PATH_KEYWORDS.any { lower.contains(it) }) return true
            return false
        }

        fun isCandidateMediaUrl(url: String, acceptHeader: String? = null): Boolean {
            val lower = url.lowercase(Locale.ROOT)
            if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
                return false
            }
            if (NON_VIDEO_EXT_REGEX.containsMatchIn(lower)) return false
            if (isBlockedAdUrl(lower)) return false
            if (lower.contains(".ts?") || lower.endsWith(".ts")) return false

            if (VIDEO_EXT_REGEX.containsMatchIn(lower)) return true
            if (lower.contains("/hls/") && lower.contains("index")) return true
            val accept = acceptHeader?.lowercase(Locale.ROOT).orEmpty()
            if (accept.contains("application/vnd.apple.mpegurl") ||
                accept.contains("application/x-mpegurl") ||
                accept.contains("video/mp4") ||
                accept.contains("video/x-flv") ||
                accept.contains("video/x-matroska")
            ) {
                return true
            }
            return false
        }
    }

    @SuppressLint("SetJavaScriptEnabled", "AddJavascriptInterface")
    fun sniff(
        url: String,
        userAgent: String?,
        referer: String?,
        adBlocker: Boolean,
        timeoutMs: Long,
        onComplete: (streamUrl: String?, error: String?) -> Unit,
    ) {
        val safeTimeout = timeoutMs.coerceIn(3_000L, 45_000L)
        mainHandler.post {
            cancelInternal()
            lastSniffedReferer = referer?.takeIf { it.isNotBlank() } ?: url
            lastSniffedUserAgent = userAgent?.takeIf { it.isNotBlank() }

            val completed = AtomicBoolean(false)
            fun finish(
                streamUrl: String?,
                error: String?,
                detectedReferer: String? = null,
            ) {
                if (!completed.compareAndSet(false, true)) return
                activeCancelCallback = null
                if (!detectedReferer.isNullOrBlank()) {
                    lastSniffedReferer = detectedReferer
                }
                mainHandler.post {
                    cancelInternal(notifyPending = false)
                    onComplete(streamUrl, error)
                }
            }
            activeCancelCallback = {
                if (completed.compareAndSet(false, true)) {
                    onComplete(null, "CANCELLED")
                }
            }

            try {
                val webView = WebView(activity)
                val container = FrameLayout(activity).apply {
                    visibility = View.INVISIBLE
                    alpha = 0f
                    isClickable = false
                    isFocusable = false
                    addView(webView, FrameLayout.LayoutParams(1, 1))
                }

                val root = activity.window?.decorView as? ViewGroup
                root?.addView(container, ViewGroup.LayoutParams(1, 1))
                activeContainer = container
                activeWebView = webView

                webView.settings.apply {
                    javaScriptEnabled = true
                    domStorageEnabled = true
                    mediaPlaybackRequiresUserGesture = false
                    mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
                    cacheMode = WebSettings.LOAD_NO_CACHE
                    blockNetworkImage = true
                    loadsImagesAutomatically = false
                    if (!userAgent.isNullOrBlank()) {
                        userAgentString = userAgent
                    } else {
                        lastSniffedUserAgent = userAgentString
                    }
                }

                webView.addJavascriptInterface(
                    object {
                        @JavascriptInterface
                        fun onCandidateUrl(rawUrl: String?, pageReferer: String?) {
                            val clean = rawUrl?.trim()?.replace("\\/", "/").orEmpty()
                            if (clean.isEmpty()) return
                            if (adBlocker && isBlockedAdUrl(clean)) return
                            if (isCandidateMediaUrl(clean)) {
                                finish(clean, null, pageReferer)
                            }
                        }

                        @JavascriptInterface
                        fun onDirectM3u8Url(rawUrl: String?, pageReferer: String?) {
                            val clean = rawUrl?.trim()?.replace("\\/", "/").orEmpty()
                            if (clean.isEmpty()) return
                            if (!clean.startsWith("http://") && !clean.startsWith("https://")) return
                            if (adBlocker && isBlockedAdUrl(clean)) return
                            finish(clean, null, pageReferer)
                        }
                    },
                    "FiraSnifferBridge",
                )

                webView.webChromeClient = WebChromeClient()
                webView.webViewClient = object : WebViewClient() {
                    override fun shouldInterceptRequest(
                        view: WebView?,
                        request: WebResourceRequest?,
                    ): WebResourceResponse? {
                        val reqUrl = request?.url?.toString() ?: return null
                        if (adBlocker && isBlockedAdUrl(reqUrl)) {
                            return WebResourceResponse(
                                "text/plain",
                                "utf-8",
                                ByteArrayInputStream(ByteArray(0)),
                            )
                        }
                        val reqHeaders = request.requestHeaders
                        val accept = reqHeaders?.get("Accept") ?: reqHeaders?.get("accept")
                        if (isCandidateMediaUrl(reqUrl, accept)) {
                            val reqRef = reqHeaders?.get("Referer") ?: reqHeaders?.get("referer")
                            finish(reqUrl, null, reqRef)
                            return WebResourceResponse(
                                "text/plain",
                                "utf-8",
                                ByteArrayInputStream(ByteArray(0)),
                            )
                        }
                        return super.shouldInterceptRequest(view, request)
                    }

                    override fun onPageStarted(
                        view: WebView?,
                        pageUrl: String?,
                        favicon: Bitmap?,
                    ) {
                        if (pageUrl != null && isCandidateMediaUrl(pageUrl)) {
                            finish(pageUrl, null, referer)
                        }
                    }

                    override fun onPageFinished(view: WebView?, pageUrl: String?) {
                        if (completed.get() || view == null) return
                        view.evaluateJavascript(JS_STREAM_HOOK, null)
                    }
                }

                val runnable = Runnable { finish(null, "TIMEOUT") }
                timeoutRunnable = runnable
                mainHandler.postDelayed(runnable, safeTimeout)

                val extraHeaders = HashMap<String, String>()
                if (!referer.isNullOrBlank()) {
                    extraHeaders["Referer"] = referer
                }
                if (extraHeaders.isEmpty()) {
                    webView.loadUrl(url)
                } else {
                    webView.loadUrl(url, extraHeaders)
                }
            } catch (e: Exception) {
                finish(null, e.message ?: "WEBVIEW_SNIFF_ERROR")
            }
        }
    }

    fun cancel() {
        mainHandler.post { cancelInternal() }
    }

    private fun cancelInternal(notifyPending: Boolean = true) {
        val pendingCancel = activeCancelCallback
        activeCancelCallback = null
        if (notifyPending) {
            pendingCancel?.invoke()
        }

        timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutRunnable = null

        activeWebView?.let { wv ->
            try {
                wv.removeJavascriptInterface("FiraSnifferBridge")
                wv.stopLoading()
                wv.webViewClient = WebViewClient()
                wv.webChromeClient = null
                wv.loadUrl("about:blank")
                wv.clearHistory()
                wv.removeAllViews()
                (wv.parent as? ViewGroup)?.removeView(wv)
                wv.destroy()
            } catch (_: Exception) {
                // Best-effort WebView teardown.
            }
        }
        activeWebView = null

        activeContainer?.let { container ->
            try {
                (container.parent as? ViewGroup)?.removeView(container)
            } catch (_: Exception) {
                // Best-effort container detach.
            }
        }
        activeContainer = null
    }
}
