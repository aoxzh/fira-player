package dev.fira.fira_player

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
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
 * `useWebview: true` rules. Loads an episode page in a detached 0x0 invisible
 * WebView, optionally blocks ad/tracker requests, intercepts HLS/MP4/FLV media
 * URLs, resolves once within [timeoutMs], and destroys the WebView cleanly.
 */
class WebViewSniffer(private val activity: Activity) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeWebView: WebView? = null
    private var activeContainer: FrameLayout? = null
    private var timeoutRunnable: Runnable? = null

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
            pattern = """\.(m3u8|mp4|flv|mpd|webm)(\?|$|#)""",
            option = RegexOption.IGNORE_CASE,
        )

        private val NON_VIDEO_EXT_REGEX = Regex(
            pattern = """\.(js|css|png|jpg|jpeg|gif|webp|svg|ico|woff|woff2|ttf|otf|html|htm)(\?|$|#)""",
            option = RegexOption.IGNORE_CASE,
        )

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
                accept.contains("video/x-flv")
            ) {
                return true
            }
            return false
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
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

            val completed = AtomicBoolean(false)
            fun finish(streamUrl: String?, error: String?) {
                if (!completed.compareAndSet(false, true)) return
                mainHandler.post {
                    cancelInternal()
                    onComplete(streamUrl, error)
                }
            }

            try {
                val webView = WebView(activity)
                val container = FrameLayout(activity).apply {
                    visibility = View.INVISIBLE
                    alpha = 0f
                    isClickable = false
                    isFocusable = false
                    addView(
                        webView,
                        FrameLayout.LayoutParams(1, 1),
                    )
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
                    }
                }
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
                        val accept = request.requestHeaders?.get("Accept")
                        if (isCandidateMediaUrl(reqUrl, accept)) {
                            finish(reqUrl, null)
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
                            finish(pageUrl, null)
                        }
                    }

                    override fun onPageFinished(view: WebView?, pageUrl: String?) {
                        if (completed.get() || view == null) return
                        // Probe HTML5 <video> / <source> elements in case the player
                        // populated src dynamically before firing a network fetch.
                        view.evaluateJavascript(
                            "(function(){var v=document.querySelector('video,video source');return v?(v.currentSrc||v.src||''):'';})();",
                        ) { raw ->
                            val candidate = raw
                                ?.trim()
                                ?.removeSurrounding("\"")
                                ?.replace("\\/", "/")
                                .orEmpty()
                            if (candidate.isNotEmpty() && isCandidateMediaUrl(candidate)) {
                                finish(candidate, null)
                            }
                        }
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

    private fun cancelInternal() {
        timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutRunnable = null

        activeWebView?.let { wv ->
            try {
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
