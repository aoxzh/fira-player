package dev.fira.fira_player

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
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
 * Clean-room MPL-2.0 offscreen Android WebView video stream sniffer.
 *
 * Supports two modes:
 * 1. [sniff]: Fast single-stream sniffer (backward-compatible for Kazumi `useWebview: true` rules).
 * 2. [sniffCandidates]: Multi-candidate sniffer with a brief settle window after the first
 *    video URL hit so main videos aren't aborted by a 3s pre-roll ad, returning candidate
 *    metadata including origin-safe cookies from [CookieManager], MIME type, referer,
 *    user-agent, optional content length, and `<video>` element duration.
 */
class WebViewSniffer(private val activity: Activity) {

    data class SniffedCandidate(
        val url: String,
        val mimeType: String? = null,
        val cookie: String? = null,
        val referer: String? = null,
        val userAgent: String? = null,
        val contentLength: Long? = null,
        val durationSeconds: Double? = null,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "url" to url,
            "mimeType" to mimeType,
            "cookie" to cookie,
            "referer" to referer,
            "userAgent" to userAgent,
            "contentLength" to contentLength,
            "durationSeconds" to durationSeconds,
        )
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeWebView: WebView? = null
    private var activeContainer: FrameLayout? = null
    @Volatile
    private var timeoutRunnable: Runnable? = null
    @Volatile
    private var settleRunnable: Runnable? = null
    @Volatile
    private var activeCancelCallback: (() -> Unit)? = null

    /** Captured stream metadata (also preserves the winning request's Referer/UA/Cookie). */
    @Volatile
    var lastSniffedReferer: String? = null
        private set

    @Volatile
    var lastSniffedUserAgent: String? = null
        private set

    @Volatile
    var lastSniffedCookie: String? = null
        private set

    companion object {
        private const val DEFAULT_SETTLE_WINDOW_MS = 2_800L
        private const val MIN_SETTLE_WINDOW_MS = 500L
        private const val MAX_SETTLE_WINDOW_MS = 8_000L
        private const val MAX_CANDIDATES = 32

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
  function report(u, dur) {
    try {
      if (typeof u === 'string' && u.length > 8 && window.FiraSnifferBridge) {
        var safeDur = (typeof dur === 'number' && isFinite(dur) && dur > 0) ? dur : -1;
        window.FiraSnifferBridge.onCandidateUrl(u, document.referrer || location.href, safeDur);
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
      var videos = document.querySelectorAll('video');
      for (var v = 0; v < videos.length; v++) {
        var vel = videos[v];
        var vDur = (typeof vel.duration === 'number' && isFinite(vel.duration) && vel.duration > 0) ? vel.duration : -1;
        var vSrc = vel.currentSrc || vel.src || vel.getAttribute('src') || '';
        if (vSrc && vSrc.indexOf('blob:') !== 0) report(vSrc, vDur);
        if (!vel.__firaDurHooked) {
          vel.__firaDurHooked = true;
          vel.addEventListener('loadedmetadata', function() {
            try {
              var s = this.currentSrc || this.src || this.getAttribute('src') || '';
              if (s && s.indexOf('blob:') !== 0) report(s, this.duration);
            } catch (_) {}
          });
        }
        var sources = vel.querySelectorAll('source');
        for (var j = 0; j < sources.length; j++) {
          var sSrc = sources[j].src || sources[j].getAttribute('src') || '';
          if (sSrc && sSrc.indexOf('blob:') !== 0) report(sSrc, vDur);
        }
      }
      var looseSources = document.querySelectorAll('source');
      for (var i = 0; i < looseSources.length; i++) {
        var src = looseSources[i].src || looseSources[i].getAttribute('src') || '';
        if (src && src.indexOf('blob:') !== 0) report(src, -1);
      }
    } catch (_) {}
  }
  try {
    var origFetch = window.fetch;
    if (origFetch) {
      window.fetch = function(input) {
        try { report(typeof input === 'string' ? input : (input && input.url) || '', -1); } catch (_) {}
        return origFetch.apply(this, arguments);
      };
    }
  } catch (_) {}
  // BlobParser hook: inspect Response.prototype.text() for #EXTM3U playlists
  // (catches obfuscated/extensionless HLS endpoints used by modern video players).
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
        report(targetUrl, -1);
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
                accept.contains("video/x-matroska") ||
                accept.contains("video/webm") ||
                accept.contains("application/dash+xml")
            ) {
                return true
            }
            return false
        }

        fun inferMimeType(url: String, acceptHeader: String? = null, forceHls: Boolean = false): String? {
            if (forceHls) return "application/vnd.apple.mpegurl"
            val path = url.substringBefore('?').substringBefore('#').lowercase(Locale.ROOT)
            when {
                path.endsWith(".m3u8") -> return "application/vnd.apple.mpegurl"
                path.endsWith(".mp4") -> return "video/mp4"
                path.endsWith(".mpd") -> return "application/dash+xml"
                path.endsWith(".webm") -> return "video/webm"
                path.endsWith(".mkv") -> return "video/x-matroska"
                path.endsWith(".flv") -> return "video/x-flv"
            }
            val accept = acceptHeader?.lowercase(Locale.ROOT).orEmpty()
            return when {
                accept.contains("application/vnd.apple.mpegurl") || accept.contains("application/x-mpegurl") ->
                    "application/vnd.apple.mpegurl"
                accept.contains("application/dash+xml") -> "application/dash+xml"
                accept.contains("video/mp4") -> "video/mp4"
                accept.contains("video/webm") -> "video/webm"
                accept.contains("video/x-matroska") -> "video/x-matroska"
                accept.contains("video/x-flv") -> "video/x-flv"
                else -> null
            }
        }

        /**
         * Reads cookies scoped strictly to [candidateUrl]'s own origin/domain/path
         * from Android's [CookieManager] (never attaching another origin's cookies).
         */
        fun readOriginSafeCookie(candidateUrl: String): String? {
            val lower = candidateUrl.lowercase(Locale.ROOT)
            if (!lower.startsWith("http://") && !lower.startsWith("https://")) return null
            if (isBlockedAdUrl(lower)) return null
            return try {
                CookieManager.getInstance().getCookie(candidateUrl)?.trim()?.takeIf { it.isNotEmpty() }
            } catch (_: Throwable) {
                null
            }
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
            lastSniffedCookie = null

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
                if (!streamUrl.isNullOrBlank()) {
                    lastSniffedCookie = readOriginSafeCookie(streamUrl)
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
                val webView = createOffscreenWebView(userAgent)

                webView.addJavascriptInterface(
                    object {
                        @JavascriptInterface
                        fun onCandidateUrl(rawUrl: String?, pageReferer: String?, durationSec: Double) {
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

                loadPage(webView, url, referer)
            } catch (e: Exception) {
                finish(null, e.message ?: "WEBVIEW_SNIFF_ERROR")
            }
        }
    }

    /**
     * Multi-candidate video sniffer: after the first video URL hit, waits a brief
     * [settleWindowMs] settle window so a short pre-roll ad cannot abort sniffing
     * before the main video & quality variants load.
     */
    @SuppressLint("SetJavaScriptEnabled", "AddJavascriptInterface")
    fun sniffCandidates(
        url: String,
        userAgent: String?,
        referer: String?,
        adBlocker: Boolean = true,
        timeoutMs: Long = 15_000L,
        settleWindowMs: Long = DEFAULT_SETTLE_WINDOW_MS,
        onComplete: (candidates: List<SniffedCandidate>) -> Unit,
    ) {
        val safeTimeout = timeoutMs.coerceIn(3_000L, 45_000L)
        val safeSettle = settleWindowMs.coerceIn(MIN_SETTLE_WINDOW_MS, MAX_SETTLE_WINDOW_MS)
        mainHandler.post {
            cancelInternal()
            val defaultReferer = referer?.takeIf { it.isNotBlank() } ?: url
            lastSniffedReferer = defaultReferer
            lastSniffedUserAgent = userAgent?.takeIf { it.isNotBlank() }
            lastSniffedCookie = null

            val completed = AtomicBoolean(false)
            val settleScheduled = AtomicBoolean(false)
            val candidatesLock = Any()
            val candidates = LinkedHashMap<String, SniffedCandidate>()

            fun finishWithSnapshot() {
                if (!completed.compareAndSet(false, true)) return
                activeCancelCallback = null
                val snapshot = synchronized(candidatesLock) { candidates.values.toList() }
                snapshot.firstOrNull()?.let { first ->
                    if (!first.referer.isNullOrBlank()) lastSniffedReferer = first.referer
                    if (!first.cookie.isNullOrBlank()) lastSniffedCookie = first.cookie
                }
                mainHandler.post {
                    cancelInternal(notifyPending = false)
                    onComplete(snapshot)
                }
            }

            fun recordCandidate(
                candidateUrl: String,
                mimeType: String?,
                detectedReferer: String?,
                contentLength: Long? = null,
                durationSeconds: Double? = null,
            ) {
                if (completed.get()) return
                val clean = candidateUrl.trim().replace("\\/", "/")
                if (!clean.startsWith("http://") && !clean.startsWith("https://")) return
                if (adBlocker && isBlockedAdUrl(clean)) return

                val effectiveRef = detectedReferer?.takeIf { it.isNotBlank() } ?: defaultReferer
                val effectiveUa = lastSniffedUserAgent
                val cookie = readOriginSafeCookie(clean)
                val cleanDur = durationSeconds?.takeIf { it.isFinite() && it > 0.0 }
                val cleanLen = contentLength?.takeIf { it > 0L }

                var shouldScheduleSettle = false
                synchronized(candidatesLock) {
                    val existing = candidates[clean]
                    if (existing != null) {
                        candidates[clean] = existing.copy(
                            mimeType = existing.mimeType ?: mimeType,
                            cookie = existing.cookie ?: cookie,
                            referer = existing.referer ?: effectiveRef,
                            userAgent = existing.userAgent ?: effectiveUa,
                            contentLength = existing.contentLength ?: cleanLen,
                            durationSeconds = existing.durationSeconds ?: cleanDur,
                        )
                    } else if (candidates.size < MAX_CANDIDATES) {
                        candidates[clean] = SniffedCandidate(
                            url = clean,
                            mimeType = mimeType,
                            cookie = cookie,
                            referer = effectiveRef,
                            userAgent = effectiveUa,
                            contentLength = cleanLen,
                            durationSeconds = cleanDur,
                        )
                        shouldScheduleSettle = true
                    }
                }

                if (shouldScheduleSettle && settleScheduled.compareAndSet(false, true)) {
                    mainHandler.post {
                        if (completed.get()) return@post
                        val runnable = Runnable { finishWithSnapshot() }
                        settleRunnable = runnable
                        mainHandler.postDelayed(runnable, safeSettle)
                    }
                }
            }

            activeCancelCallback = {
                if (completed.compareAndSet(false, true)) {
                    val snapshot = synchronized(candidatesLock) { candidates.values.toList() }
                    onComplete(snapshot)
                }
            }

            try {
                val webView = createOffscreenWebView(userAgent)

                webView.addJavascriptInterface(
                    object {
                        @JavascriptInterface
                        fun onCandidateUrl(rawUrl: String?, pageReferer: String?, durationSec: Double) {
                            val clean = rawUrl?.trim()?.replace("\\/", "/").orEmpty()
                            if (clean.isEmpty()) return
                            if (adBlocker && isBlockedAdUrl(clean)) return
                            if (isCandidateMediaUrl(clean)) {
                                recordCandidate(
                                    candidateUrl = clean,
                                    mimeType = inferMimeType(clean),
                                    detectedReferer = pageReferer,
                                    durationSeconds = durationSec.takeIf { it > 0.0 },
                                )
                            }
                        }

                        @JavascriptInterface
                        fun onDirectM3u8Url(rawUrl: String?, pageReferer: String?) {
                            val clean = rawUrl?.trim()?.replace("\\/", "/").orEmpty()
                            if (clean.isEmpty()) return
                            if (!clean.startsWith("http://") && !clean.startsWith("https://")) return
                            if (adBlocker && isBlockedAdUrl(clean)) return
                            recordCandidate(
                                candidateUrl = clean,
                                mimeType = inferMimeType(clean, forceHls = true),
                                detectedReferer = pageReferer,
                            )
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
                            recordCandidate(
                                candidateUrl = reqUrl,
                                mimeType = inferMimeType(reqUrl, accept),
                                detectedReferer = reqRef,
                            )
                        }
                        // Allow non-ad requests to proceed during the brief settle window so
                        // main video requests and <video> metadata/duration can still load.
                        return super.shouldInterceptRequest(view, request)
                    }

                    override fun onPageStarted(
                        view: WebView?,
                        pageUrl: String?,
                        favicon: Bitmap?,
                    ) {
                        if (pageUrl != null && isCandidateMediaUrl(pageUrl)) {
                            recordCandidate(
                                candidateUrl = pageUrl,
                                mimeType = inferMimeType(pageUrl),
                                detectedReferer = referer,
                            )
                        }
                    }

                    override fun onPageFinished(view: WebView?, pageUrl: String?) {
                        if (completed.get() || view == null) return
                        view.evaluateJavascript(JS_STREAM_HOOK, null)
                    }
                }

                val runnable = Runnable { finishWithSnapshot() }
                timeoutRunnable = runnable
                mainHandler.postDelayed(runnable, safeTimeout)

                loadPage(webView, url, referer)
            } catch (_: Exception) {
                finishWithSnapshot()
            }
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun createOffscreenWebView(userAgent: String?): WebView {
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

        try {
            CookieManager.getInstance().setAcceptCookie(true)
            CookieManager.getInstance().setAcceptThirdPartyCookies(webView, true)
        } catch (_: Throwable) {
            // Ignore CookieManager quirks on stripped OEM WebViews.
        }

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
        return webView
    }

    private fun loadPage(webView: WebView, url: String, referer: String?) {
        val extraHeaders = HashMap<String, String>()
        if (!referer.isNullOrBlank()) {
            extraHeaders["Referer"] = referer
        }
        if (extraHeaders.isEmpty()) {
            webView.loadUrl(url)
        } else {
            webView.loadUrl(url, extraHeaders)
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
        settleRunnable?.let { mainHandler.removeCallbacks(it) }
        settleRunnable = null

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
