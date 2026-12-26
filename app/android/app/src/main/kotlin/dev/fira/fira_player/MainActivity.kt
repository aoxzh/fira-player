package dev.fira.fira_player

import android.Manifest
import android.annotation.TargetApi
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "dev.fira.player/updater"
        private const val SNIFFER_CHANNEL = "dev.fira.player/sniffer"
        private const val STORAGE_CHANNEL = "dev.fira.player/storage"
        private const val PLATFORM_CHANNEL = "dev.fira.player/platform"
        private const val MEDIA_SESSION_CHANNEL = "dev.fira.player/media_session"
        private const val FRAME_RATE_CHANNEL = "dev.fira.player/frame_rate"
        private const val MEDIA_PERMISSION_REQ_CODE = 9410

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
    private var platformChannel: MethodChannel? = null
    private var mediaSessionChannel: MethodChannel? = null
    private var frameRateChannel: MethodChannel? = null
    private var media3MethodChannel: MethodChannel? = null
    private var media3EventChannel: EventChannel? = null
    private var media3Controller: FiraMedia3Controller? = null
    private var displayCapabilitiesChannel: MethodChannel? = null
    private var displayCapabilityProbe: FiraDisplayCapabilityProbe? = null
    private var frameRateController: FiraFrameRateController? = null
    private var autoPipEnabled: Boolean = false
    private var pipIsPlaying: Boolean = true
    private var pipAspectWidth: Int = DEFAULT_PIP_ASPECT_WIDTH
    private var pipAspectHeight: Int = DEFAULT_PIP_ASPECT_HEIGHT
    private var pipControlReceiver: BroadcastReceiver? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Register JavaVM and applicationContext for Rust JNI (CredentialCipher & ndk-context)
        // and bootstrap Android BD-J process env vars (JAVA_HOME / LIBBLURAY_CP / _JAVA_OPTIONS)
        // before Dart or MediaKit loads libmpv.so.
        System.loadLibrary("fira_bridge")
        initRustAndroidContext(applicationContext)
        BlurayAndroidRuntime.bootstrapEnvironment(applicationContext)
        super.onCreate(savedInstanceState)
        val afr = FiraFrameRateController(this).also { frameRateController = it }
        afr.enableHighRefreshRate()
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
        val media3 = FiraMedia3Controller(this).also { media3Controller = it }
        media3MethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraMedia3Controller.METHOD_CHANNEL,
        ).also { it.setMethodCallHandler(media3) }
        media3EventChannel = EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraMedia3Controller.EVENT_CHANNEL,
        ).also { it.setStreamHandler(media3) }
        val capProbe = FiraDisplayCapabilityProbe(this).also { displayCapabilityProbe = it }
        displayCapabilitiesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FiraDisplayCapabilityProbe.METHOD_CHANNEL,
        ).also { it.setMethodCallHandler(capProbe) }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATER_CHANNEL,
        ).setMethodCallHandler { call, result ->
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

        val sniffer = WebViewSniffer(this).also { webViewSniffer = it }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SNIFFER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "sniffVideoUrl" -> {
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

                "cancelSniff" -> {
                    sniffer.cancel()
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            STORAGE_CHANNEL,
        ).setMethodCallHandler { call, result ->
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
                    result.success(enterPipInternal(aspectWidth, aspectHeight))
                }

                "setAutoPipEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val aspectWidth = call.argument<Number>("aspectWidth")?.toInt()
                    val aspectHeight = call.argument<Number>("aspectHeight")?.toInt()
                    val playing = call.argument<Boolean>("playing")
                    if (playing != null) pipIsPlaying = playing
                    result.success(setAutoPipEnabledInternal(enabled, aspectWidth, aspectHeight))
                }

                "updatePipPlaybackState" -> {
                    val playing = call.argument<Boolean>("playing") ?: true
                    val aspectWidth = call.argument<Number>("aspectWidth")?.toInt()
                    val aspectHeight = call.argument<Number>("aspectHeight")?.toInt()
                    pipIsPlaying = playing
                    updatePipAspect(aspectWidth, aspectHeight)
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

                else -> result.notImplemented()
            }
        }
        registerPipControlReceiver()
        configureMediaSessionChannel(flutterEngine)
        configureFrameRateChannel(flutterEngine)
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
        val afr = frameRateController ?: FiraFrameRateController(this).also {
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
        media3Controller?.dispose()
        media3Controller = null
        displayCapabilitiesChannel?.setMethodCallHandler(null)
        displayCapabilitiesChannel = null
        displayCapabilityProbe = null
        platformChannel?.setMethodCallHandler(null)
        platformChannel = null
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
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onStop() {
        super.onStop()
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        // When backgroundAudioEnabled == true (or when PiP is active / rotating),
        // keep audio & the foreground MediaPlaybackService running uninterrupted.
        // When backgroundAudioEnabled == false and user leaves the app without PiP,
        // request pause so background audio is disabled cleanly.
        if (!inPip &&
            !isChangingConfigurations &&
            FiraMediaPlaybackService.isSessionActive() &&
            !FiraMediaPlaybackService.isBackgroundAudioEnabled() &&
            FiraMediaPlaybackService.isCurrentlyPlaying()
        ) {
            notifyMediaSessionAction("pause", emptyMap())
        }
    }

    override fun onDestroy() {
        unregisterPipControlReceiver()
        pendingStoragePermissionResult?.success(false)
        pendingStoragePermissionResult = null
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
        media3Controller?.dispose()
        media3Controller = null
        displayCapabilitiesChannel?.setMethodCallHandler(null)
        displayCapabilitiesChannel = null
        displayCapabilityProbe = null
        platformChannel?.setMethodCallHandler(null)
        platformChannel = null
        webViewSniffer?.cancel()
        webViewSniffer = null
        super.onDestroy()
    }
}
