package dev.fira.fira_player

import android.Manifest
import android.annotation.TargetApi
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "dev.fira.player/updater"
        private const val FILE_DROP_CHANNEL = "dev.fira.player/file_drop"
        private const val DEEP_LINK_CHANNEL = "dev.fira.player/deep_link"
        private const val EXTERNAL_PLAYER_CHANNEL = "fira_player/external_player"
        private const val SNIFFER_CHANNEL = "dev.fira.player/sniffer"
        private const val STORAGE_CHANNEL = "dev.fira.player/storage"
        private const val PLATFORM_CHANNEL = "dev.fira.player/platform"
        private const val NETWORK_EVENT_CHANNEL = "dev.fira.player/network"
        private const val MEDIA_SESSION_CHANNEL = "dev.fira.player/media_session"
        private const val FRAME_RATE_CHANNEL = "dev.fira.player/frame_rate"
        private const val DEVICE_CONTROLS_CHANNEL = "fira.player/android_device_controls"
        private const val MEDIA_PERMISSION_REQ_CODE = 9410
        private const val NOTIFICATION_PERMISSION_REQ_CODE = 9411

        private val ALLOWED_EXTERNAL_PLAYER_SCHEMES = setOf(
            "http", "https", "file", "content", "rtsp", "rtmp", "smb", "dav", "davs", "webdav",
        )

        // Android PictureInPictureParams enforces aspect ratio strictly within
        // [1/2.39, 2.39] (~[0.41841004, 2.39]). Clamping slightly inside prevents
        // IllegalArgumentException from floating-point rounding.
        private const val MIN_PIP_ASPECT_RATIO = 0.4185
        private const val MAX_PIP_ASPECT_RATIO = 2.389
        private const val DEFAULT_PIP_ASPECT_WIDTH = 16
        private const val DEFAULT_PIP_ASPECT_HEIGHT = 9
        private const val ACTION_PIP_CONTROL = "dev.fira.player.action.PIP_CONTROL"
        private const val EXTRA_PIP_CONTROL_TYPE = "control_type"
        private const val PIP_CONTROL_REWIND = "rewind"
        private const val PIP_CONTROL_PLAY_PAUSE = "play_pause"
        private const val PIP_CONTROL_FORWARD = "forward"
        private const val PIP_REQ_REWIND = 1001
        private const val PIP_REQ_PLAY_PAUSE = 1002
        private const val PIP_REQ_FORWARD = 1003
    }

    private var webViewSniffer: WebViewSniffer? = null
    private var pendingStoragePermissionResult: MethodChannel.Result? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var platformChannel: MethodChannel? = null
    private var fileDropChannel: MethodChannel? = null
    private val pendingOpenedFiles = ArrayList<String>()
    private var fileDropReady: Boolean = false
    private var deepLinkChannel: MethodChannel? = null
    private var pendingInitialDeepLink: String? = null
    private var deepLinkReady: Boolean = false
    private var externalPlayerChannel: MethodChannel? = null
    private var updaterChannel: MethodChannel? = null
    private var snifferChannel: MethodChannel? = null
    private var storageChannel: MethodChannel? = null
    private val intentIoExecutorLock = Any()
    private var intentIoExecutor: ExecutorService? = null
    private var networkEventChannel: EventChannel? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var deviceControlsChannel: MethodChannel? = null
    private var mediaSessionChannel: MethodChannel? = null
    private var frameRateChannel: MethodChannel? = null
    private var media3MethodChannel: MethodChannel? = null
    private var media3EventChannel: EventChannel? = null
    private var media3Controller: FiraMedia3Controller? = null
    private var mpvHdrMethodChannel: MethodChannel? = null
    private var mpvHdrEventChannel: EventChannel? = null
    private var mpvHdrSurfaceController: FiraMpvHdrSurfaceController? = null
    private var deviceProfileChannel: MethodChannel? = null
    private var crashBlackboxChannel: MethodChannel? = null
    private var crashBlackboxPlugin: FiraCrashBlackboxPlugin? = null
    private var displayCapabilitiesChannel: MethodChannel? = null
    private var displayCapabilityProbe: FiraDisplayCapabilityProbe? = null
    private var frameRateController: FiraFrameRateController? = null
    private var autoPipEnabled: Boolean = false
    private var pipIsPlaying: Boolean = true
    private var pipAspectWidth: Int = DEFAULT_PIP_ASPECT_WIDTH
    private var pipAspectHeight: Int = DEFAULT_PIP_ASPECT_HEIGHT
    private var pipSourceRectHint: Rect? = null
    private var pipControlReceiver: BroadcastReceiver? = null
    private var isActivityStarted: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // Register JavaVM and applicationContext for Rust JNI (CredentialCipher & ndk-context)
        // and bootstrap Android BD-J process env vars (JAVA_HOME / LIBBLURAY_CP / _JAVA_OPTIONS)
        // before Dart or MediaKit loads libmpv.so.
        System.loadLibrary("fira_bridge")
        initRustAndroidContext(applicationContext)
        FiraCrashBlackboxPlugin.installUncaughtExceptionHandler(applicationContext)
        BlurayAndroidRuntime.bootstrapEnvironment(applicationContext)
        super.onCreate(savedInstanceState)
        configureEdgeToEdgeAndCutout()
        val afr = FiraFrameRateController(
            activity = this,
            videoSurfaceProvider = {
                media3Controller?.activeVideoSurfaceView
                    ?: mpvHdrSurfaceController?.activeVideoSurfaceView
            },
        ).also { frameRateController = it }
        afr.enableHighRefreshRate()
        captureIncomingViewIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureIncomingViewIntent(intent)
    }

    private fun captureIncomingViewIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_VIEW && action != Intent.ACTION_SEND) return

        val uris = LinkedHashSet<Uri>()
        intent.data?.let { uris.add(it) }
        intent.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i)?.uri?.let { uris.add(it) }
            }
        }
        if (action == Intent.ACTION_SEND) {
            val extraUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            extraUri?.let { uris.add(it) }
        }
        if (uris.isEmpty()) return

        val mediaUris = ArrayList<Uri>(uris.size)
        for (uri in uris) {
            if (uri.scheme.equals("fira", ignoreCase = true)) {
                dispatchIncomingDeepLink(uri.toString())
            } else {
                mediaUris.add(uri)
            }
        }
        if (mediaUris.isEmpty()) return

        val intentMimeType = intent.type
        val hasContentUri = mediaUris.any { it.scheme.equals("content", ignoreCase = true) }
        if (hasContentUri) {
            // Move ContentResolver queries and up-to-16 MiB sidecar file copies off the UI thread.
            try {
                getOrCreateIntentIoExecutor().execute {
                    val resolvedPaths = ArrayList<String>(mediaUris.size)
                    for (uri in mediaUris) {
                        val resolved = resolveIncomingUri(uri, intentMimeType)
                        if (!resolved.isNullOrBlank()) {
                            resolvedPaths.add(resolved)
                        }
                    }
                    if (resolvedPaths.isNotEmpty()) {
                        deliverResolvedOpenedFiles(resolvedPaths)
                    }
                }
            } catch (_: Throwable) {
                // Executor shut down during Activity teardown.
            }
        } else {
            val resolvedPaths = ArrayList<String>(mediaUris.size)
            for (uri in mediaUris) {
                val resolved = resolveIncomingUri(uri, intentMimeType)
                if (!resolved.isNullOrBlank()) {
                    resolvedPaths.add(resolved)
                }
            }
            if (resolvedPaths.isNotEmpty()) {
                deliverResolvedOpenedFiles(resolvedPaths)
            }
        }
    }

    private fun getOrCreateIntentIoExecutor(): ExecutorService =
        synchronized(intentIoExecutorLock) {
            val existing = intentIoExecutor
            if (existing != null && !existing.isShutdown) {
                existing
            } else {
                Executors.newSingleThreadExecutor { runnable ->
                    Thread(runnable, "fira-intent-io").apply { isDaemon = true }
                }.also { intentIoExecutor = it }
            }
        }

    private fun shutdownIntentIoExecutor() {
        synchronized(intentIoExecutorLock) {
            intentIoExecutor?.shutdownNow()
            intentIoExecutor = null
        }
    }

    private fun dispatchIncomingDeepLink(rawUri: String) {
        val trimmed = rawUri.trim()
        if (trimmed.isEmpty()) return
        val channel = deepLinkChannel
        if (deepLinkReady && channel != null) {
            runOnUiThread {
                try {
                    if (deepLinkChannel === channel) {
                        channel.invokeMethod("onDeepLink", trimmed)
                    } else {
                        pendingInitialDeepLink = trimmed
                    }
                } catch (_: Throwable) {
                    pendingInitialDeepLink = trimmed
                }
            }
        } else {
            pendingInitialDeepLink = trimmed
        }
    }

    private fun deliverResolvedOpenedFiles(resolvedPaths: List<String>) {
        val channel = fileDropChannel
        if (fileDropReady && channel != null) {
            runOnUiThread {
                try {
                    if (fileDropChannel === channel) {
                        channel.invokeMethod("onFilesDropped", resolvedPaths)
                    } else {
                        synchronized(pendingOpenedFiles) {
                            pendingOpenedFiles.addAll(resolvedPaths)
                        }
                    }
                } catch (_: Throwable) {
                    synchronized(pendingOpenedFiles) {
                        pendingOpenedFiles.addAll(resolvedPaths)
                    }
                }
            }
        } else {
            synchronized(pendingOpenedFiles) {
                pendingOpenedFiles.addAll(resolvedPaths)
            }
        }
    }

    private fun resolveIncomingUri(uri: Uri, intentMimeType: String?): String? {
        val scheme = uri.scheme?.lowercase().orEmpty()
        return when (scheme) {
            "file" -> uri.path?.takeIf { it.isNotBlank() } ?: uri.toString()
            "http", "https", "rtsp", "rtmp", "rtmps", "rtp", "udp" -> uri.toString()
            "content" -> {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                } catch (_: Throwable) {
                    // Temporary read grants from external file managers are still valid for this Activity.
                }
                val displayName = queryContentDisplayName(uri)
                val ext = displayName
                    ?.substringAfterLast('.', missingDelimiterValue = "")
                    ?.lowercase()
                    .orEmpty()
                val isSmallSidecar = ext in setOf(
                    "srt", "ass", "ssa", "vtt", "sup", "sub", "idx",
                    "m3u", "m3u8", "xspf", "pls",
                )
                if (isSmallSidecar) {
                    copySmallContentUriToCache(uri, displayName ?: "opened.$ext") ?: uri.toString()
                } else {
                    // Keep large video content:// URIs zero-copy so Media3 / ContentResolver streams directly.
                    val mime = (intentMimeType ?: contentResolver.getType(uri)).orEmpty().lowercase()
                    if (mime.startsWith("audio/") && ext == "cue") {
                        null
                    } else {
                        uri.toString()
                    }
                }
            }
            else -> null
        }
    }

    private fun queryContentDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(
                uri,
                arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    cursor.getString(0)?.trim()?.takeIf { it.isNotEmpty() }
                } else {
                    null
                }
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun copySmallContentUriToCache(uri: Uri, displayName: String): String? {
        return try {
            val safeName = displayName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                .ifBlank { "opened_sidecar" }
            val dir = File(cacheDir, "opened_external").apply { mkdirs() }
            val outFile = File(dir, "${System.currentTimeMillis()}_$safeName")
            val maxBytes = 16L * 1024L * 1024L
            var written = 0L
            contentResolver.openInputStream(uri)?.use { input ->
                outFile.outputStream().use { output ->
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        written += n
                        if (written > maxBytes) {
                            outFile.delete()
                            return null
                        }
                        output.write(buf, 0, n)
                    }
                }
            } ?: return null
            outFile.absolutePath
        } catch (_: Throwable) {
            null
        }
    }

    private fun configureEdgeToEdgeAndCutout() {
        try {
            WindowCompat.setDecorFitsSystemWindows(window, false)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                window.attributes = window.attributes.apply {
                    layoutInDisplayCutoutMode =
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                window.attributes = window.attributes.apply {
                    layoutInDisplayCutoutMode =
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                }
            }
            if (Build.VERSION.SDK_INT < 35) {
                @Suppress("DEPRECATION")
                window.statusBarColor = Color.TRANSPARENT
                @Suppress("DEPRECATION")
                window.navigationBarColor = Color.TRANSPARENT
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                window.isNavigationBarContrastEnforced = false
                if (Build.VERSION.SDK_INT < 35) {
                    @Suppress("DEPRECATION")
                    window.isStatusBarContrastEnforced = false
                }
            }
        } catch (_: Throwable) {
            // Never disrupt Activity launch on OEM window quirks.
        }
    }

    private external fun initRustAndroidContext(context: Context)

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode {
        // Transparent FlutterSurfaceView allows FiraMedia3Controller's hardware 10-bit HDR /
        // Dolby Vision SurfaceView to composite beneath Flutter's player OSD when active.
        // All normal app screens paint opaque Scaffold backgrounds so appearance is unchanged.
        return FlutterActivityLaunchConfigs.BackgroundMode.transparent
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        deviceProfileChannel = FiraDeviceProfilePlugin.register(
            flutterEngine.dartExecutor.binaryMessenger,
            applicationContext,
        )
        val blackbox = FiraCrashBlackboxPlugin(applicationContext).also {
            crashBlackboxPlugin = it
        }
        crashBlackboxChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraCrashBlackboxPlugin.METHOD_CHANNEL,
        ).also { it.setMethodCallHandler(blackbox) }
        val media3 = FiraMedia3Controller(
            activity = this,
            onBeforeAttach = { mpvHdrSurfaceController?.dispose() },
            shouldRestoreFlutterZOrder = { mpvHdrSurfaceController?.isAttached != true },
            onVideoSurfaceRecreated = { frameRateController?.reapplyVideoSurfaceFrameRate() },
        ).also { media3Controller = it }
        media3MethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraMedia3Controller.METHOD_CHANNEL,
        ).also { it.setMethodCallHandler(media3) }
        media3EventChannel = EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraMedia3Controller.EVENT_CHANNEL,
        ).also { it.setStreamHandler(media3) }
        val mpvHdr = FiraMpvHdrSurfaceController(
            activity = this,
            onBeforeAttach = {
                if (media3Controller?.hasActiveUnderlay == true) {
                    media3Controller?.dispose()
                }
            },
            shouldRestoreFlutterZOrder = { media3Controller?.hasActiveUnderlay != true },
            onVideoSurfaceRecreated = { frameRateController?.reapplyVideoSurfaceFrameRate() },
        ).also { mpvHdrSurfaceController = it }
        mpvHdrMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraMpvHdrSurfaceController.METHOD_CHANNEL,
        ).also { it.setMethodCallHandler(mpvHdr) }
        mpvHdrEventChannel = EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraMpvHdrSurfaceController.EVENT_CHANNEL,
        ).also { it.setStreamHandler(mpvHdr) }
        val capProbe = FiraDisplayCapabilityProbe(this).also { displayCapabilityProbe = it }
        displayCapabilitiesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraDisplayCapabilityProbe.METHOD_CHANNEL,
        ).also { it.setMethodCallHandler(capProbe) }
        fileDropChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FILE_DROP_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialFiles" -> {
                        fileDropReady = true
                        val drained = synchronized(pendingOpenedFiles) {
                            val copy = ArrayList(pendingOpenedFiles)
                            pendingOpenedFiles.clear()
                            copy
                        }
                        result.success(drained)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        deepLinkChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEEP_LINK_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialDeepLink" -> {
                        deepLinkReady = true
                        val initial = pendingInitialDeepLink
                        pendingInitialDeepLink = null
                        result.success(initial)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        externalPlayerChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            EXTERNAL_PLAYER_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "launchIntent" -> result.success(launchExternalPlayerIntent(call))
                    else -> result.notImplemented()
                }
            }
        }
        updaterChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATER_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "canRequestPackageInstalls" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(allowed)
                }

                "openInstallPermissionSettings" -> {
                    try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            )
                        } else {
                            Intent(Settings.ACTION_SECURITY_SETTINGS)
                        }
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }

                "installApk" -> {
                    val path = call.argument<String>("path")?.trim()
                    if (path.isNullOrEmpty()) {
                        result.error("INVALID_PATH", "APK path is required", null)
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    if (!file.exists() || !file.isFile) {
                        result.error("FILE_NOT_FOUND", "APK file not found: $path", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val authority = "$packageName.fileprovider"
                        val contentUri = FileProvider.getUriForFile(this, authority, file)
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_ACTIVITY_NEW_TASK,
                            )
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("INSTALL_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
        }

        val sniffer = WebViewSniffer(this).also { webViewSniffer = it }
        snifferChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SNIFFER_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "sniffVideoUrl", "sniffUrl" -> {
                    val url = call.argument<String>("url")?.trim()
                    if (url.isNullOrEmpty() ||
                        (!url.startsWith("http://") && !url.startsWith("https://"))
                    ) {
                        result.error("INVALID_URL", "Valid http(s) URL is required", null)
                        return@setMethodCallHandler
                    }
                    val userAgent = call.argument<String>("userAgent")
                    val referer = call.argument<String>("referer")
                    val adBlocker = call.argument<Boolean>("adBlocker") ?: true
                    val timeoutMs = (call.argument<Number>("timeoutMs")?.toLong()) ?: 15_000L

                    sniffer.sniff(
                        url = url,
                        userAgent = userAgent,
                        referer = referer,
                        adBlocker = adBlocker,
                        timeoutMs = timeoutMs,
                    ) { streamUrl, error ->
                        if (streamUrl != null) {
                            result.success(
                                mapOf(
                                    "streamUrl" to streamUrl,
                                    "referer" to sniffer.lastSniffedReferer,
                                    "userAgent" to sniffer.lastSniffedUserAgent,
                                    "cookie" to sniffer.lastSniffedCookie,
                                    "usedNativeWebView" to true,
                                ),
                            )
                        } else {
                            result.success(
                                mapOf(
                                    "streamUrl" to null,
                                    "error" to (error ?: "NO_STREAM_FOUND"),
                                    "usedNativeWebView" to true,
                                ),
                            )
                        }
                    }
                }

                "sniffCandidates" -> {
                    val url = call.argument<String>("url")?.trim()
                    if (url.isNullOrEmpty() ||
                        (!url.startsWith("http://") && !url.startsWith("https://"))
                    ) {
                        result.error("INVALID_URL", "Valid http(s) URL is required", null)
                        return@setMethodCallHandler
                    }
                    val userAgent = call.argument<String>("userAgent")
                    val referer = call.argument<String>("referer")
                    val adBlocker = call.argument<Boolean>("adBlocker") ?: true
                    val timeoutMs = (call.argument<Number>("timeoutMs")?.toLong()) ?: 15_000L
                    val settleWindowMs = (call.argument<Number>("settleWindowMs")?.toLong()) ?: 2_800L

                    sniffer.sniffCandidates(
                        url = url,
                        userAgent = userAgent,
                        referer = referer,
                        adBlocker = adBlocker,
                        timeoutMs = timeoutMs,
                        settleWindowMs = settleWindowMs,
                    ) { candidates ->
                        result.success(candidates.map { it.toMap() })
                    }
                }

                "cancelSniff" -> {
                    sniffer.cancel()
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
        }

        storageChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            STORAGE_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestMediaPermission" -> {
                    val perm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        Manifest.permission.READ_MEDIA_VIDEO
                    } else {
                        Manifest.permission.READ_EXTERNAL_STORAGE
                    }
                    if (ContextCompat.checkSelfPermission(this, perm) ==
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(true)
                    } else {
                        pendingStoragePermissionResult?.success(false)
                        pendingStoragePermissionResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(perm),
                            MEDIA_PERMISSION_REQ_CODE,
                        )
                    }
                }

                else -> result.notImplemented()
            }
        }
        }

        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PLATFORM_CHANNEL,
        )
        platformChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getAndroidSdkVersion" -> result.success(Build.VERSION.SDK_INT)

                "getAndroidRuntimePaths" -> {
                    result.success(BlurayAndroidRuntime.describeRuntimePaths(applicationContext))
                }

                "setProcessEnv" -> {
                    val name = call.argument<String>("name")?.trim()
                    val value = call.argument<String>("value")
                    if (name.isNullOrEmpty() || value == null) {
                        result.error("INVALID_ARGS", "name and value are required", null)
                        return@setMethodCallHandler
                    }
                    result.success(BlurayAndroidRuntime.setEnv(name, value))
                }

                "applyAndroidBdjEnv" -> {
                    val applied = BlurayAndroidRuntime.applyEnvironment(
                        context = applicationContext,
                        customJavaHome = call.argument<String>("javaHome"),
                        customBdjClasspath = call.argument<String>("bdjClasspath"),
                        customCacheDir = call.argument<String>("cacheDir"),
                        customPersistentDir = call.argument<String>("persistentDir"),
                        extraJavaOptions = call.argument<String>("extraJavaOptions"),
                    )
                    result.success(applied)
                }

                "prepareExtractedBdjRuntime" -> {
                    val path = call.argument<String>("path")?.trim()
                    if (path.isNullOrEmpty()) {
                        result.error("INVALID_PATH", "path is required", null)
                        return@setMethodCallHandler
                    }
                    result.success(
                        BlurayAndroidRuntime.prepareExtractedRuntime(applicationContext, path),
                    )
                }

                "isPipSupported" -> {
                    result.success(isPipSupported())
                }

                "enterPip" -> {
                    val aspectWidth = call.argument<Number>("aspectWidth")?.toInt()
                    val aspectHeight = call.argument<Number>("aspectHeight")?.toInt()
                    val playing = call.argument<Boolean>("playing")
                    if (playing != null) pipIsPlaying = playing
                    parseSourceRectHint(call)?.let { pipSourceRectHint = it }
                    result.success(enterPipInternal(aspectWidth, aspectHeight))
                }

                "setAutoPipEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val aspectWidth = call.argument<Number>("aspectWidth")?.toInt()
                    val aspectHeight = call.argument<Number>("aspectHeight")?.toInt()
                    val playing = call.argument<Boolean>("playing")
                    if (playing != null) pipIsPlaying = playing
                    if (!enabled) {
                        pipSourceRectHint = null
                    } else {
                        parseSourceRectHint(call)?.let { pipSourceRectHint = it }
                    }
                    result.success(setAutoPipEnabledInternal(enabled, aspectWidth, aspectHeight))
                }

                "updatePipPlaybackState", "updatePlaybackState" -> {
                    val playing = call.argument<Boolean>("playing") ?: true
                    val aspectWidth = call.argument<Number>("aspectWidth")?.toInt()
                    val aspectHeight = call.argument<Number>("aspectHeight")?.toInt()
                    pipIsPlaying = playing
                    updatePipAspect(aspectWidth, aspectHeight)
                    parseSourceRectHint(call)?.let { pipSourceRectHint = it }
                    result.success(refreshPipParamsInternal())
                }

                "getScreenBrightness" -> {
                    result.success(getScreenBrightnessInternal())
                }

                "setScreenBrightness" -> {
                    val value = call.argument<Number>("brightness")?.toFloat()
                    result.success(setScreenBrightnessInternal(value))
                }

                "resetScreenBrightness" -> {
                    result.success(setScreenBrightnessInternal(null))
                }

                "isActiveNetworkMetered" -> {
                    result.success(isActiveNetworkMeteredInternal())
                }

                "getNetworkEnvironment" -> {
                    result.success(getNetworkEnvironmentInternal())
                }

                else -> result.notImplemented()
            }
        }
        configureNetworkEventChannel(flutterEngine)
        registerPipControlReceiver()
        configureMediaSessionChannel(flutterEngine)
        configureFrameRateChannel(flutterEngine)
        configureDeviceControlsChannel(flutterEngine)
    }

    private fun configureNetworkEventChannel(flutterEngine: FlutterEngine) {
        val evChannel = EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NETWORK_EVENT_CHANNEL,
        )
        networkEventChannel = evChannel
        evChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                if (events == null) return
                runOnUiThread {
                    try {
                        events.success(getNetworkEnvironmentInternal())
                    } catch (_: Throwable) {}
                }
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                    ?: return
                unregisterNetworkCallback()
                val cb = object : ConnectivityManager.NetworkCallback() {
                    private fun push() {
                        val snapshot = getNetworkEnvironmentInternal()
                        runOnUiThread {
                            try {
                                events.success(snapshot)
                            } catch (_: Throwable) {}
                        }
                    }

                    override fun onAvailable(network: Network) = push()
                    override fun onLost(network: Network) = push()
                    override fun onCapabilitiesChanged(
                        network: Network,
                        networkCapabilities: NetworkCapabilities,
                    ) = push()
                }
                try {
                    cm.registerDefaultNetworkCallback(cb)
                    networkCallback = cb
                } catch (_: Throwable) {}
            }

            override fun onCancel(arguments: Any?) {
                unregisterNetworkCallback()
            }
        })
    }

    private fun unregisterNetworkCallback() {
        val cb = networkCallback ?: return
        networkCallback = null
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            cm?.unregisterNetworkCallback(cb)
        } catch (_: Throwable) {}
    }

    private fun isActiveNetworkMeteredInternal(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            if (cm.isActiveNetworkMetered) return true
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
                    !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                    !caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                ) {
                    return true
                }
            }
            false
        } catch (_: Throwable) {
            false
        }
    }

    private fun getNetworkEnvironmentInternal(): Map<String, Any?> {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            if (cm == null) {
                return mapOf(
                    "connectionType" to "unknown",
                    "metered" to false,
                    "away" to false,
                )
            }
            val caps = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                cm.getNetworkCapabilities(cm.activeNetwork)
            } else {
                null
            }
            val connectionType = when {
                caps == null -> "offline"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
                else -> "unknown"
            }
            val metered = cm.isActiveNetworkMetered ||
                connectionType == "cellular" ||
                (caps != null && !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED))
            val away = connectionType == "cellular"
            mapOf(
                "connectionType" to connectionType,
                "metered" to metered,
                "away" to away,
            )
        } catch (_: Throwable) {
            mapOf(
                "connectionType" to "unknown",
                "metered" to false,
                "away" to false,
            )
        }
    }

    private fun configureDeviceControlsChannel(flutterEngine: FlutterEngine) {
        val dcChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_CONTROLS_CHANNEL,
        )
        deviceControlsChannel = dcChannel
        dcChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "isAndroidTv" -> {
                    result.success(isAndroidTvInternal())
                }

                "getMediaVolume" -> {
                    result.success(getMediaVolumeInternal())
                }

                "setMediaVolume" -> {
                    val volume = call.argument<Number>("volume")?.toDouble()
                    result.success(setMediaVolumeInternal(volume))
                }

                "getBatteryStatus" -> {
                    result.success(getBatteryStatusInternal())
                }

                "requestNotificationPermission" -> {
                    requestNotificationPermissionInternal(result)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun isAndroidTvInternal(): Boolean {
        return try {
            val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
            val isTvMode = uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
            val hasLeanback = packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
            isTvMode || hasLeanback
        } catch (_: Throwable) {
            false
        }
    }

    private fun getMediaVolumeInternal(): Double {
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0.5
            val maxVol = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            val minVol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                am.getStreamMinVolume(AudioManager.STREAM_MUSIC)
            } else {
                0
            }
            val curVol = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            val span = (maxVol - minVol).coerceAtLeast(1)
            ((curVol - minVol).toDouble() / span.toDouble()).coerceIn(0.0, 1.0)
        } catch (_: Throwable) {
            0.5
        }
    }

    private fun setMediaVolumeInternal(requested: Double?): Boolean {
        if (requested == null || !requested.isFinite()) return false
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
            val clamped = requested.coerceIn(0.0, 1.0)
            val maxVol = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            val minVol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                am.getStreamMinVolume(AudioManager.STREAM_MUSIC)
            } else {
                0
            }
            val span = (maxVol - minVol).coerceAtLeast(1)
            val targetIndex = (minVol + (clamped * span).roundToInt()).coerceIn(minVol, maxVol)
            // flags = 0: adjust STREAM_MUSIC cleanly without spamming system volume HUD.
            am.setStreamVolume(AudioManager.STREAM_MUSIC, targetIndex, 0)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun getBatteryStatusInternal(): Map<String, Any> {
        return try {
            val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            val sticky = try {
                registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            } catch (_: Throwable) {
                null
            }
            var level = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
            if (level !in 0..100 && sticky != null) {
                val rawLevel = sticky.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                val rawScale = sticky.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
                if (rawLevel >= 0 && rawScale > 0) {
                    level = ((rawLevel * 100f) / rawScale.toFloat()).roundToInt()
                }
            }
            val safeLevel = level.coerceIn(0, 100)
            val status = sticky?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
            val charging = if (status >= 0) {
                status == BatteryManager.BATTERY_STATUS_CHARGING ||
                    status == BatteryManager.BATTERY_STATUS_FULL
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && bm != null) {
                bm.isCharging
            } else {
                false
            }
            mapOf(
                "level" to safeLevel,
                "charging" to charging,
            )
        } catch (_: Throwable) {
            mapOf(
                "level" to 100,
                "charging" to false,
            )
        }
    }

    private fun resolveExternalPlayerUri(rawTarget: String): Uri? {
        val trimmed = rawTarget.trim()
        if (trimmed.isEmpty() || trimmed.any { it == '\u0000' || it == '\r' || it == '\n' }) {
            return null
        }
        val parsed = Uri.parse(trimmed)
        val scheme = parsed.scheme?.lowercase()
        if (scheme == null) {
            val file = File(trimmed)
            return try {
                FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            } catch (_: Throwable) {
                Uri.fromFile(file)
            }
        }
        if (scheme !in ALLOWED_EXTERNAL_PLAYER_SCHEMES) {
            return null
        }
        if (scheme == "file") {
            val filePath = parsed.path?.takeIf { it.isNotBlank() }
            if (filePath != null) {
                val file = File(filePath)
                return try {
                    FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                } catch (_: Throwable) {
                    parsed
                }
            }
        }
        return parsed
    }

    private fun launchExternalPlayerIntent(call: MethodCall): Boolean {
        val requestedAction = call.argument<String>("action")?.trim().orEmpty()
        if (requestedAction.isNotEmpty() && requestedAction != Intent.ACTION_VIEW) {
            return false
        }
        val rawUri = call.argument<String>("uri")?.trim().orEmpty()
        val mediaUri = resolveExternalPlayerUri(rawUri) ?: return false

        val rawMime = call.argument<String>("mimeType")?.trim().orEmpty()
        if (rawMime.any { it == '\u0000' || it == '\r' || it == '\n' }) {
            return false
        }
        val safeMime = rawMime.ifEmpty { "video/*" }

        val targetPackage = call.argument<String>("packageName")
            ?.trim()
            ?.takeIf { it.isNotEmpty() && !it.any { c -> c == '\u0000' || c == '\r' || c == '\n' } }
        val cleanTitle = call.argument<String>("title")
            ?.trim()
            ?.takeIf { it.isNotEmpty() && !it.any { c -> c == '\u0000' || c == '\r' || c == '\n' } }
        val rawSubUri = call.argument<String>("subtitleUri")?.trim().orEmpty()
        val subtitleUri = if (rawSubUri.isNotEmpty()) resolveExternalPlayerUri(rawSubUri) else null

        val viewIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(mediaUri, safeMime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            if (cleanTitle != null) {
                putExtra("title", cleanTitle)
                putExtra(Intent.EXTRA_TITLE, cleanTitle)
            }
            if (subtitleUri != null) {
                // MX Player (`subs`: Uri[]) and VLC (`subtitles_location`: String) conventions.
                putExtra("subs", arrayOf(subtitleUri))
                putExtra("subtitles_location", subtitleUri.toString())
                val clip = ClipData.newRawUri("media", mediaUri)
                clip.addItem(ClipData.Item(subtitleUri))
                clipData = clip
            }
            if (targetPackage != null) {
                setPackage(targetPackage)
            }
        }

        return try {
            if (targetPackage != null) {
                startActivity(viewIntent)
            } else {
                val chooser = Intent.createChooser(viewIntent, cleanTitle ?: "Open with").apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(chooser)
            }
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        } catch (_: Throwable) {
            false
        }
    }

    private fun requestNotificationPermissionInternal(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        val perm = Manifest.permission.POST_NOTIFICATIONS
        if (ContextCompat.checkSelfPermission(this, perm) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        pendingNotificationPermissionResult?.success(false)
        pendingNotificationPermissionResult = result
        try {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(perm),
                NOTIFICATION_PERMISSION_REQ_CODE,
            )
        } catch (_: Throwable) {
            pendingNotificationPermissionResult = null
            result.success(false)
        }
    }

    private fun configureMediaSessionChannel(flutterEngine: FlutterEngine) {
        val msChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_SESSION_CHANNEL,
        )
        mediaSessionChannel = msChannel
        FiraMediaPlaybackService.setActionListener { actionType, extras ->
            notifyMediaSessionAction(actionType, extras)
        }
        msChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startSession" -> {
                    val title = call.argument<String>("title") ?: "Fira Player"
                    val subtitle = call.argument<String>("subtitle")
                    val durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0L
                    val artworkPath = call.argument<String>("artworkPath")
                    val artworkUrl = call.argument<String>("artworkUrl")
                    val backgroundAudioEnabled = call.argument<Boolean>("backgroundAudioEnabled") ?: true
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: true
                    val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                    val speed = call.argument<Number>("speed")?.toFloat() ?: 1.0f
                    val canSkipNext = call.argument<Boolean>("canSkipNext") ?: false
                    val canSkipPrev = call.argument<Boolean>("canSkipPrev") ?: false

                    val ok = FiraMediaPlaybackService.startOrUpdateSession(
                        context = this,
                        title = title,
                        subtitle = subtitle,
                        durationMs = durationMs,
                        artworkPath = artworkPath,
                        backgroundAudioEnabled = backgroundAudioEnabled,
                        isPlaying = isPlaying,
                        positionMs = positionMs,
                        speed = speed,
                        canSkipNext = canSkipNext,
                        canSkipPrev = canSkipPrev,
                        artworkUrl = artworkUrl,
                    )
                    result.success(ok)
                }

                "updatePlaybackState" -> {
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                    val speed = call.argument<Number>("speed")?.toFloat() ?: 1.0f
                    val canSkipNext = call.argument<Boolean>("canSkipNext") ?: false
                    val canSkipPrev = call.argument<Boolean>("canSkipPrev") ?: false
                    val durationMs = call.argument<Number>("durationMs")?.toLong()
                    val title = call.argument<String>("title")
                    val subtitle = call.argument<String>("subtitle")
                    val artworkPath = call.argument<String>("artworkPath")
                    val artworkUrl = call.argument<String>("artworkUrl")
                    val backgroundAudioEnabled = call.argument<Boolean>("backgroundAudioEnabled")

                    val ok = FiraMediaPlaybackService.updatePlaybackState(
                        context = this,
                        isPlaying = isPlaying,
                        positionMs = positionMs,
                        speed = speed,
                        canSkipNext = canSkipNext,
                        canSkipPrev = canSkipPrev,
                        durationMs = durationMs,
                        title = title,
                        subtitle = subtitle,
                        artworkPath = artworkPath,
                        backgroundAudioEnabled = backgroundAudioEnabled,
                        artworkUrl = artworkUrl,
                    )
                    result.success(ok)
                }

                "setBackgroundAudioEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    result.success(FiraMediaPlaybackService.setBackgroundAudioEnabled(this, enabled))
                }

                "stopSession" -> {
                    result.success(FiraMediaPlaybackService.stopSession(this))
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun configureFrameRateChannel(flutterEngine: FlutterEngine) {
        val afr = frameRateController ?: FiraFrameRateController(
            activity = this,
            videoSurfaceProvider = {
                media3Controller?.activeVideoSurfaceView
                    ?: mpvHdrSurfaceController?.activeVideoSurfaceView
            },
        ).also {
            frameRateController = it
        }
        val frChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FRAME_RATE_CHANNEL,
        )
        frameRateChannel = frChannel
        frChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "matchFrameRate" -> {
                    val fps = call.argument<Number>("fps")?.toDouble() ?: 0.0
                    val allowNonSeamless = call.argument<Boolean>("allowNonSeamless") ?: false
                    result.success(afr.matchFrameRate(fps, allowNonSeamless))
                }

                "restoreDefaultFrameRate" -> {
                    result.success(afr.restoreDefaultFrameRate())
                }

                "getDisplayRefreshCapabilities" -> {
                    result.success(afr.getDisplayRefreshCapabilities())
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun notifyMediaSessionAction(actionType: String, extras: Map<String, Any?>) {
        val channel = mediaSessionChannel ?: return
        val payload = HashMap<String, Any?>(extras.size + 1)
        payload["type"] = actionType
        payload.putAll(extras)
        try {
            runOnUiThread {
                try {
                    if (mediaSessionChannel === channel) {
                        channel.invokeMethod("onMediaAction", payload)
                    }
                } catch (_: Throwable) {
                    // Ignore if Flutter engine detached.
                }
            }
        } catch (_: Throwable) {
            // Ignore lifecycle race.
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        unregisterPipControlReceiver()
        FiraMediaPlaybackService.setActionListener(null)
        mediaSessionChannel?.setMethodCallHandler(null)
        mediaSessionChannel = null
        frameRateChannel?.setMethodCallHandler(null)
        frameRateChannel = null
        media3MethodChannel?.setMethodCallHandler(null)
        media3MethodChannel = null
        media3EventChannel?.setStreamHandler(null)
        media3EventChannel = null
        mpvHdrMethodChannel?.setMethodCallHandler(null)
        mpvHdrMethodChannel = null
        mpvHdrEventChannel?.setStreamHandler(null)
        mpvHdrEventChannel = null
        media3Controller?.dispose()
        media3Controller = null
        mpvHdrSurfaceController?.dispose()
        mpvHdrSurfaceController = null
        deviceProfileChannel?.setMethodCallHandler(null)
        deviceProfileChannel = null
        crashBlackboxChannel?.setMethodCallHandler(null)
        crashBlackboxChannel = null
        crashBlackboxPlugin?.dispose()
        crashBlackboxPlugin = null
        displayCapabilitiesChannel?.setMethodCallHandler(null)
        displayCapabilitiesChannel = null
        displayCapabilityProbe = null
        deviceControlsChannel?.setMethodCallHandler(null)
        deviceControlsChannel = null
        unregisterNetworkCallback()
        networkEventChannel?.setStreamHandler(null)
        networkEventChannel = null
        platformChannel?.setMethodCallHandler(null)
        platformChannel = null
        fileDropChannel?.setMethodCallHandler(null)
        fileDropChannel = null
        fileDropReady = false
        deepLinkChannel?.setMethodCallHandler(null)
        deepLinkChannel = null
        deepLinkReady = false
        externalPlayerChannel?.setMethodCallHandler(null)
        externalPlayerChannel = null
        updaterChannel?.setMethodCallHandler(null)
        updaterChannel = null
        snifferChannel?.setMethodCallHandler(null)
        snifferChannel = null
        storageChannel?.setMethodCallHandler(null)
        storageChannel = null
        webViewSniffer?.cancel()
        webViewSniffer = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun getScreenBrightnessInternal(): Double {
        return try {
            val current = window.attributes.screenBrightness
            if (current >= 0f) {
                current.toDouble().coerceIn(0.01, 1.0)
            } else {
                val sys = Settings.System.getInt(
                    contentResolver,
                    Settings.System.SCREEN_BRIGHTNESS,
                    128,
                )
                (sys.toDouble() / 255.0).coerceIn(0.05, 1.0)
            }
        } catch (_: Throwable) {
            0.5
        }
    }

    private fun setScreenBrightnessInternal(value: Float?): Boolean {
        return try {
            runOnUiThread {
                try {
                    val attrs = window.attributes
                    attrs.screenBrightness = if (value == null || value < 0f) {
                        WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    } else {
                        value.coerceIn(0.01f, 1.0f)
                    }
                    window.attributes = attrs
                } catch (_: Throwable) {
                    // Ignore OEM window attribute quirks.
                }
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun registerPipControlReceiver() {
        if (pipControlReceiver != null || !isPipSupported()) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != ACTION_PIP_CONTROL) return
                val controlType = intent.getStringExtra(EXTRA_PIP_CONTROL_TYPE) ?: return
                notifyPipAction(controlType)
            }
        }
        try {
            ContextCompat.registerReceiver(
                this,
                receiver,
                IntentFilter(ACTION_PIP_CONTROL),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            pipControlReceiver = receiver
        } catch (_: Throwable) {
            // Never crash on OEM broadcast registration quirks.
        }
    }

    private fun unregisterPipControlReceiver() {
        val receiver = pipControlReceiver ?: return
        pipControlReceiver = null
        try {
            unregisterReceiver(receiver)
        } catch (_: Throwable) {
            // Receiver may already be unregistered.
        }
    }

    private fun notifyPipAction(controlType: String) {
        val channel = platformChannel ?: return
        try {
            runOnUiThread {
                try {
                    if (platformChannel === channel) {
                        channel.invokeMethod("onPipAction", controlType)
                    }
                } catch (_: Throwable) {}
            }
        } catch (_: Throwable) {}
    }

    @TargetApi(Build.VERSION_CODES.O)
    private fun buildPipRemoteAction(
        iconResId: Int,
        title: String,
        controlType: String,
        requestCode: Int,
    ): RemoteAction {
        val intent = Intent(ACTION_PIP_CONTROL)
            .setPackage(packageName)
            .putExtra(EXTRA_PIP_CONTROL_TYPE, controlType)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pending = PendingIntent.getBroadcast(this, requestCode, intent, flags)
        return RemoteAction(
            Icon.createWithResource(this, iconResId),
            title,
            title,
            pending,
        )
    }

    @TargetApi(Build.VERSION_CODES.O)
    private fun buildPipActions(isPlaying: Boolean): List<RemoteAction> {
        return listOf(
            buildPipRemoteAction(
                iconResId = android.R.drawable.ic_media_rew,
                title = "Rewind 10s",
                controlType = PIP_CONTROL_REWIND,
                requestCode = PIP_REQ_REWIND,
            ),
            buildPipRemoteAction(
                iconResId = if (isPlaying) {
                    android.R.drawable.ic_media_pause
                } else {
                    android.R.drawable.ic_media_play
                },
                title = if (isPlaying) "Pause" else "Play",
                controlType = PIP_CONTROL_PLAY_PAUSE,
                requestCode = PIP_REQ_PLAY_PAUSE,
            ),
            buildPipRemoteAction(
                iconResId = android.R.drawable.ic_media_ff,
                title = "Forward 10s",
                controlType = PIP_CONTROL_FORWARD,
                requestCode = PIP_REQ_FORWARD,
            ),
        )
    }

    private fun refreshPipParamsInternal(): Boolean {
        if (!isPipSupported()) return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val params = buildPipParams(
                    pipAspectWidth,
                    pipAspectHeight,
                    autoPipEnabled,
                    pipIsPlaying,
                )
                setPictureInPictureParams(params)
                true
            } else {
                false
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun isPipSupported(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun updatePipAspect(aspectWidth: Int?, aspectHeight: Int?) {
        if (aspectWidth != null && aspectHeight != null && aspectWidth > 0 && aspectHeight > 0) {
            pipAspectWidth = aspectWidth
            pipAspectHeight = aspectHeight
        }
    }

    private fun clampedPipAspectRatio(width: Int, height: Int): Rational {
        val safeW = if (width > 0) width else DEFAULT_PIP_ASPECT_WIDTH
        val safeH = if (height > 0) height else DEFAULT_PIP_ASPECT_HEIGHT
        val raw = safeW.toDouble() / safeH.toDouble()
        if (raw.isFinite() && raw in MIN_PIP_ASPECT_RATIO..MAX_PIP_ASPECT_RATIO) {
            return Rational(safeW, safeH)
        }
        val clamped = if (raw.isFinite()) {
            raw.coerceIn(MIN_PIP_ASPECT_RATIO, MAX_PIP_ASPECT_RATIO)
        } else {
            DEFAULT_PIP_ASPECT_WIDTH.toDouble() / DEFAULT_PIP_ASPECT_HEIGHT.toDouble()
        }
        val scaledNum = (clamped * 1000.0).roundToInt().coerceIn(419, 2389)
        return Rational(scaledNum, 1000)
    }

    private fun parseSourceRectHint(call: MethodCall): Rect? {
        val left = call.argument<Number>("sourceRectLeft")?.toInt()
        val top = call.argument<Number>("sourceRectTop")?.toInt()
        val right = call.argument<Number>("sourceRectRight")?.toInt()
        val bottom = call.argument<Number>("sourceRectBottom")?.toInt()
        if (left != null && top != null && right != null && bottom != null &&
            right > left && bottom > top
        ) {
            return Rect(left, top, right, bottom)
        }
        return null
    }

    @TargetApi(Build.VERSION_CODES.O)
    private fun buildPipParams(
        width: Int,
        height: Int,
        autoEnter: Boolean,
        isPlaying: Boolean = pipIsPlaying,
    ): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(clampedPipAspectRatio(width, height))
            .setActions(buildPipActions(isPlaying))
        pipSourceRectHint?.takeIf { !it.isEmpty }?.let { rect ->
            builder.setSourceRectHint(rect)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnter)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    private fun enterPipInternal(aspectWidth: Int?, aspectHeight: Int?): Boolean {
        if (!isPipSupported()) return false
        registerPipControlReceiver()
        updatePipAspect(aspectWidth, aspectHeight)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val params = buildPipParams(pipAspectWidth, pipAspectHeight, autoPipEnabled, pipIsPlaying)
                enterPictureInPictureMode(params)
            } else {
                false
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun setAutoPipEnabledInternal(
        enabled: Boolean,
        aspectWidth: Int?,
        aspectHeight: Int?,
    ): Boolean {
        if (!isPipSupported()) {
            autoPipEnabled = false
            return false
        }
        autoPipEnabled = enabled
        updatePipAspect(aspectWidth, aspectHeight)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val params = buildPipParams(pipAspectWidth, pipAspectHeight, autoPipEnabled, pipIsPlaying)
                setPictureInPictureParams(params)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoPipEnabled &&
            Build.VERSION.SDK_INT in Build.VERSION_CODES.O until Build.VERSION_CODES.S &&
            isPipSupported() &&
            !isInPictureInPictureMode &&
            !isFinishing &&
            !isDestroyed
        ) {
            enterPipInternal(pipAspectWidth, pipAspectHeight)
        }
    }

    @TargetApi(Build.VERSION_CODES.O)
    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        notifyPipModeChanged(isInPictureInPictureMode)
        // On Android 12+, dismissing PiP via the close button often delivers onStop()
        // while isInPictureInPictureMode is still true, then invokes this callback with
        // false while the Activity is stopped. Pause cleanly if background audio is off.
        if (!isInPictureInPictureMode && !isActivityStarted) {
            pausePlaybackIfBackgroundAudioDisallowed()
        }
    }

    private fun notifyPipModeChanged(inPipMode: Boolean) {
        val channel = platformChannel ?: return
        try {
            runOnUiThread {
                try {
                    if (platformChannel === channel) {
                        channel.invokeMethod("onPipModeChanged", inPipMode)
                    }
                } catch (_: Throwable) {
                    // Ignore if Flutter engine is already detached or not yet attached.
                }
            }
        } catch (_: Throwable) {
            // Never disrupt Activity lifecycle during PiP transitions.
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == MEDIA_PERMISSION_REQ_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingStoragePermissionResult?.success(granted)
            pendingStoragePermissionResult = null
            return
        }
        if (requestCode == NOTIFICATION_PERMISSION_REQ_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotificationPermissionResult?.success(granted)
            pendingNotificationPermissionResult = null
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onStart() {
        super.onStart()
        isActivityStarted = true
    }

    override fun onResume() {
        super.onResume()
        media3Controller?.onActivityResume()
        mpvHdrSurfaceController?.onActivityResume()
        frameRateController?.onActivityResume()
    }

    override fun onPause() {
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        media3Controller?.onActivityPause(inPip)
        mpvHdrSurfaceController?.onActivityPause(inPip)
        super.onPause()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        media3Controller?.onTrimMemory(level)
        FiraMediaPlaybackService.onMemoryPressure(level)
    }

    private fun pausePlaybackIfBackgroundAudioDisallowed() {
        if (isChangingConfigurations) return
        if (FiraMediaPlaybackService.isBackgroundAudioEnabled()) return

        val media3Paused = media3Controller?.pauseIfPlaying() == true
        val shouldNotify = media3Paused ||
            FiraMediaPlaybackService.isCurrentlyPlaying() ||
            (autoPipEnabled && pipIsPlaying)
        if (shouldNotify) {
            pipIsPlaying = false
            notifyMediaSessionAction("pause", emptyMap())
        }
    }

    override fun onStop() {
        super.onStop()
        isActivityStarted = false
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        // When backgroundAudioEnabled == true (or when PiP is active / rotating),
        // keep audio & the foreground MediaPlaybackService running uninterrupted.
        // When backgroundAudioEnabled == false and user leaves the app without PiP,
        // pause playback cleanly so audio never leaks in the background.
        if (!inPip) {
            pausePlaybackIfBackgroundAudioDisallowed()
        }
    }

    override fun onDestroy() {
        unregisterPipControlReceiver()
        pendingStoragePermissionResult?.success(false)
        pendingStoragePermissionResult = null
        pendingNotificationPermissionResult?.success(false)
        pendingNotificationPermissionResult = null
        if (isFinishing) {
            frameRateController?.restoreDefaultFrameRate()
            FiraMediaPlaybackService.stopSession(this)
        }
        FiraMediaPlaybackService.setActionListener(null)
        mediaSessionChannel?.setMethodCallHandler(null)
        mediaSessionChannel = null
        frameRateChannel?.setMethodCallHandler(null)
        frameRateChannel = null
        media3MethodChannel?.setMethodCallHandler(null)
        media3MethodChannel = null
        media3EventChannel?.setStreamHandler(null)
        media3EventChannel = null
        mpvHdrMethodChannel?.setMethodCallHandler(null)
        mpvHdrMethodChannel = null
        mpvHdrEventChannel?.setStreamHandler(null)
        mpvHdrEventChannel = null
        media3Controller?.dispose()
        media3Controller = null
        mpvHdrSurfaceController?.dispose()
        mpvHdrSurfaceController = null
        deviceProfileChannel?.setMethodCallHandler(null)
        deviceProfileChannel = null
        crashBlackboxChannel?.setMethodCallHandler(null)
        crashBlackboxChannel = null
        crashBlackboxPlugin?.dispose()
        crashBlackboxPlugin = null
        displayCapabilitiesChannel?.setMethodCallHandler(null)
        displayCapabilitiesChannel = null
        displayCapabilityProbe = null
        deviceControlsChannel?.setMethodCallHandler(null)
        deviceControlsChannel = null
        unregisterNetworkCallback()
        networkEventChannel?.setStreamHandler(null)
        networkEventChannel = null
        platformChannel?.setMethodCallHandler(null)
        platformChannel = null
        fileDropChannel?.setMethodCallHandler(null)
        fileDropChannel = null
        fileDropReady = false
        deepLinkChannel?.setMethodCallHandler(null)
        deepLinkChannel = null
        deepLinkReady = false
        externalPlayerChannel?.setMethodCallHandler(null)
        externalPlayerChannel = null
        updaterChannel?.setMethodCallHandler(null)
        updaterChannel = null
        snifferChannel?.setMethodCallHandler(null)
        snifferChannel = null
        storageChannel?.setMethodCallHandler(null)
        storageChannel = null
        webViewSniffer?.cancel()
        webViewSniffer = null
        shutdownIntentIoExecutor()
        super.onDestroy()
    }
}
