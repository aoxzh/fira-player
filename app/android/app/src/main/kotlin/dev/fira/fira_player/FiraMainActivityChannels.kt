// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.Manifest
import android.app.Activity
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.roundToInt

/**
 * Registers, dispatches, and cleans up all Flutter MethodChannels and
 * EventChannels hosted by [MainActivity], preserving every existing channel
 * name and wire contract.
 */
internal class FiraMainActivityChannels(
    private val activity: Activity,
    private val surfaceCoordinator: FiraVideoSurfaceCoordinator,
    private val frameRateController: FiraFrameRateController,
    private val pipController: FiraPipController,
    private val intentHandler: FiraIncomingIntentHandler,
) {
    companion object {
        private const val UPDATER_CHANNEL = "dev.fira.player/updater"
        private const val SNIFFER_CHANNEL = "dev.fira.player/sniffer"
        private const val STORAGE_CHANNEL = "dev.fira.player/storage"
        private const val PLATFORM_CHANNEL = "dev.fira.player/platform"
        private const val NETWORK_EVENT_CHANNEL = "dev.fira.player/network"
        private const val MEDIA_SESSION_CHANNEL = "dev.fira.player/media_session"
        private const val FRAME_RATE_CHANNEL = "dev.fira.player/frame_rate"
        private const val DEVICE_CONTROLS_CHANNEL = "fira.player/android_device_controls"
        const val MEDIA_PERMISSION_REQ_CODE = 9410
        const val NOTIFICATION_PERMISSION_REQ_CODE = 9411
    }

    var media3Controller: FiraMedia3Controller? = null
        private set
    var mpvHdrSurfaceController: FiraMpvHdrSurfaceController? = null
        private set

    private var webViewSniffer: WebViewSniffer? = null
    private var pendingStoragePermissionResult: MethodChannel.Result? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var platformChannel: MethodChannel? = null
    private var updaterChannel: MethodChannel? = null
    private var snifferChannel: MethodChannel? = null
    private var storageChannel: MethodChannel? = null
    private var networkEventChannel: EventChannel? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var deviceControlsChannel: MethodChannel? = null
    private var mediaSessionChannel: MethodChannel? = null
    private var frameRateChannel: MethodChannel? = null
    private var media3MethodChannel: MethodChannel? = null
    private var media3EventChannel: EventChannel? = null
    private var mpvHdrMethodChannel: MethodChannel? = null
    private var mpvHdrEventChannel: EventChannel? = null
    private var deviceProfileChannel: MethodChannel? = null
    private var crashBlackboxChannel: MethodChannel? = null
    private var crashBlackboxPlugin: FiraCrashBlackboxPlugin? = null
    private var downloadNotificationChannel: MethodChannel? = null
    private var downloadNotificationPlugin: FiraDownloadNotificationPlugin? = null
    private var displayCapabilitiesChannel: MethodChannel? = null
    private var displayCapabilityProbe: FiraDisplayCapabilityProbe? = null

    fun attach(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val appContext = activity.applicationContext

        deviceProfileChannel = FiraDeviceProfilePlugin.register(messenger, appContext)
        val blackbox = FiraCrashBlackboxPlugin(appContext).also { crashBlackboxPlugin = it }
        crashBlackboxChannel = MethodChannel(messenger, FiraCrashBlackboxPlugin.METHOD_CHANNEL)
            .also { it.setMethodCallHandler(blackbox) }
        val dlNotify = FiraDownloadNotificationPlugin(appContext).also { downloadNotificationPlugin = it }
        downloadNotificationChannel = MethodChannel(messenger, FiraDownloadNotificationPlugin.METHOD_CHANNEL)
            .also { it.setMethodCallHandler(dlNotify) }

        val media3 = FiraMedia3Controller(
            activity = activity,
            surfaceCoordinator = surfaceCoordinator,
        ).also { media3Controller = it }
        media3MethodChannel = MethodChannel(messenger, FiraMedia3Controller.METHOD_CHANNEL)
            .also { it.setMethodCallHandler(media3) }
        media3EventChannel = EventChannel(messenger, FiraMedia3Controller.EVENT_CHANNEL)
            .also { it.setStreamHandler(media3) }

        val mpvHdr = FiraMpvHdrSurfaceController(
            activity = activity,
            surfaceCoordinator = surfaceCoordinator,
        ).also { mpvHdrSurfaceController = it }
        mpvHdrMethodChannel = MethodChannel(messenger, FiraMpvHdrSurfaceController.METHOD_CHANNEL)
            .also { it.setMethodCallHandler(mpvHdr) }
        mpvHdrEventChannel = EventChannel(messenger, FiraMpvHdrSurfaceController.EVENT_CHANNEL)
            .also { it.setStreamHandler(mpvHdr) }

        val capProbe = FiraDisplayCapabilityProbe(activity).also { displayCapabilityProbe = it }
        displayCapabilitiesChannel = MethodChannel(messenger, FiraDisplayCapabilityProbe.METHOD_CHANNEL)
            .also { it.setMethodCallHandler(capProbe) }

        intentHandler.attachChannels(messenger)
        configureUpdaterChannel(messenger)
        configureSnifferChannel(messenger)
        configureStorageChannel(messenger)
        configurePlatformChannel(messenger)
        configureNetworkEventChannel(messenger)
        pipController.registerControlReceiver()
        configureMediaSessionChannel(messenger)
        configureFrameRateChannel(messenger)
        configureDeviceControlsChannel(messenger)
    }

    fun detach(isDestroy: Boolean) {
        pipController.unregisterControlReceiver()
        if (isDestroy) {
            pendingStoragePermissionResult?.success(false)
            pendingStoragePermissionResult = null
            pendingNotificationPermissionResult?.success(false)
            pendingNotificationPermissionResult = null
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
        surfaceCoordinator.disposeAll()
        deviceProfileChannel?.setMethodCallHandler(null)
        deviceProfileChannel = null
        crashBlackboxChannel?.setMethodCallHandler(null)
        crashBlackboxChannel = null
        crashBlackboxPlugin?.dispose()
        crashBlackboxPlugin = null
        downloadNotificationChannel?.setMethodCallHandler(null)
        downloadNotificationChannel = null
        downloadNotificationPlugin?.dispose(cancelOngoing = isDestroy)
        downloadNotificationPlugin = null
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
        intentHandler.detachChannels()
        updaterChannel?.setMethodCallHandler(null)
        updaterChannel = null
        snifferChannel?.setMethodCallHandler(null)
        snifferChannel = null
        storageChannel?.setMethodCallHandler(null)
        storageChannel = null
        webViewSniffer?.cancel()
        webViewSniffer = null
    }

    fun notifyPipAction(controlType: String) {
        val channel = platformChannel ?: return
        try {
            activity.runOnUiThread {
                try {
                    if (platformChannel === channel) {
                        channel.invokeMethod("onPipAction", controlType)
                    }
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
        }
    }

    fun notifyPipModeChanged(inPipMode: Boolean) {
        val channel = platformChannel ?: return
        try {
            activity.runOnUiThread {
                try {
                    if (platformChannel === channel) {
                        channel.invokeMethod("onPipModeChanged", inPipMode)
                    }
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
        }
    }

    fun notifyMediaSessionAction(actionType: String, extras: Map<String, Any?>) {
        val channel = mediaSessionChannel ?: return
        val payload = HashMap<String, Any?>(extras.size + 1)
        payload["type"] = actionType
        payload.putAll(extras)
        try {
            activity.runOnUiThread {
                try {
                    if (mediaSessionChannel === channel) {
                        channel.invokeMethod("onMediaAction", payload)
                    }
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
        }
    }

    fun handleRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode == MEDIA_PERMISSION_REQ_CODE) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingStoragePermissionResult?.success(granted)
            pendingStoragePermissionResult = null
            return true
        }
        if (requestCode == NOTIFICATION_PERMISSION_REQ_CODE) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotificationPermissionResult?.success(granted)
            pendingNotificationPermissionResult = null
            return true
        }
        return false
    }

    private fun configureUpdaterChannel(messenger: BinaryMessenger) {
        updaterChannel = MethodChannel(messenger, UPDATER_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "canRequestPackageInstalls" -> {
                        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            activity.packageManager.canRequestPackageInstalls()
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
                                    Uri.parse("package:${activity.packageName}"),
                                )
                            } else {
                                Intent(Settings.ACTION_SECURITY_SETTINGS)
                            }
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            activity.startActivity(intent)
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
                            val authority = "${activity.packageName}.fileprovider"
                            val contentUri = FileProvider.getUriForFile(activity, authority, file)
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(contentUri, "application/vnd.android.package-archive")
                                addFlags(
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                        Intent.FLAG_ACTIVITY_NEW_TASK,
                                )
                            }
                            activity.startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun configureSnifferChannel(messenger: BinaryMessenger) {
        val sniffer = WebViewSniffer(activity).also { webViewSniffer = it }
        snifferChannel = MethodChannel(messenger, SNIFFER_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "sniffVideoUrl", "sniffUrl" -> {
                        val url = call.argument<String>("url")?.trim()
                        if (url.isNullOrEmpty() || (!url.startsWith("http://") && !url.startsWith("https://"))) {
                            result.error("INVALID_URL", "Valid http(s) URL is required", null)
                            return@setMethodCallHandler
                        }
                        sniffer.sniff(
                            url = url,
                            userAgent = call.argument<String>("userAgent"),
                            referer = call.argument<String>("referer"),
                            adBlocker = call.argument<Boolean>("adBlocker") ?: true,
                            timeoutMs = (call.argument<Number>("timeoutMs")?.toLong()) ?: 15_000L,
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
                        if (url.isNullOrEmpty() || (!url.startsWith("http://") && !url.startsWith("https://"))) {
                            result.error("INVALID_URL", "Valid http(s) URL is required", null)
                            return@setMethodCallHandler
                        }
                        sniffer.sniffCandidates(
                            url = url,
                            userAgent = call.argument<String>("userAgent"),
                            referer = call.argument<String>("referer"),
                            adBlocker = call.argument<Boolean>("adBlocker") ?: true,
                            timeoutMs = (call.argument<Number>("timeoutMs")?.toLong()) ?: 15_000L,
                            settleWindowMs = (call.argument<Number>("settleWindowMs")?.toLong()) ?: 2_800L,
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
    }

    private fun configureStorageChannel(messenger: BinaryMessenger) {
        storageChannel = MethodChannel(messenger, STORAGE_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestMediaPermission" -> {
                        val perm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            Manifest.permission.READ_MEDIA_VIDEO
                        } else {
                            Manifest.permission.READ_EXTERNAL_STORAGE
                        }
                        if (ContextCompat.checkSelfPermission(activity, perm) == PackageManager.PERMISSION_GRANTED) {
                            result.success(true)
                        } else {
                            pendingStoragePermissionResult?.success(false)
                            pendingStoragePermissionResult = result
                            ActivityCompat.requestPermissions(activity, arrayOf(perm), MEDIA_PERMISSION_REQ_CODE)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun configurePlatformChannel(messenger: BinaryMessenger) {
        val appContext = activity.applicationContext
        platformChannel = MethodChannel(messenger, PLATFORM_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAndroidSdkVersion" -> result.success(Build.VERSION.SDK_INT)

                    "getAndroidRuntimePaths" ->
                        result.success(BlurayAndroidRuntime.describeRuntimePaths(appContext))

                    "setProcessEnv" -> {
                        val name = call.argument<String>("name")?.trim()
                        val value = call.argument<String>("value")
                        if (name.isNullOrEmpty() || value == null) {
                            result.error("INVALID_ARGS", "name and value are required", null)
                            return@setMethodCallHandler
                        }
                        result.success(BlurayAndroidRuntime.setEnv(name, value))
                    }

                    "applyAndroidBdjEnv" -> result.success(
                        BlurayAndroidRuntime.applyEnvironment(
                            context = appContext,
                            customJavaHome = call.argument<String>("javaHome"),
                            customBdjClasspath = call.argument<String>("bdjClasspath"),
                            customCacheDir = call.argument<String>("cacheDir"),
                            customPersistentDir = call.argument<String>("persistentDir"),
                            extraJavaOptions = call.argument<String>("extraJavaOptions"),
                        ),
                    )

                    "prepareExtractedBdjRuntime" -> {
                        val path = call.argument<String>("path")?.trim()
                        if (path.isNullOrEmpty()) {
                            result.error("INVALID_PATH", "path is required", null)
                            return@setMethodCallHandler
                        }
                        result.success(BlurayAndroidRuntime.prepareExtractedRuntime(appContext, path))
                    }

                    "isPipSupported" -> result.success(pipController.isPipSupported())
                    "enterPip" -> result.success(pipController.handleEnterPip(call))
                    "setAutoPipEnabled" -> result.success(pipController.handleSetAutoPipEnabled(call))
                    "updatePipPlaybackState", "updatePlaybackState" ->
                        result.success(pipController.handleUpdatePlaybackState(call))

                    "getScreenBrightness" -> result.success(getScreenBrightnessInternal())
                    "setScreenBrightness" ->
                        result.success(setScreenBrightnessInternal(call.argument<Number>("brightness")?.toFloat()))
                    "resetScreenBrightness" -> result.success(setScreenBrightnessInternal(null))

                    "isActiveNetworkMetered" -> result.success(isActiveNetworkMeteredInternal())
                    "getNetworkEnvironment" -> result.success(getNetworkEnvironmentInternal())

                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun configureNetworkEventChannel(messenger: BinaryMessenger) {
        networkEventChannel = EventChannel(messenger, NETWORK_EVENT_CHANNEL).also { evChannel ->
            evChannel.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    if (events == null) return
                    activity.runOnUiThread {
                        try {
                            events.success(getNetworkEnvironmentInternal())
                        } catch (_: Throwable) {
                        }
                    }
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
                    val cm = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                        ?: return
                    unregisterNetworkCallback()
                    val cb = object : ConnectivityManager.NetworkCallback() {
                        private fun push() {
                            val snapshot = getNetworkEnvironmentInternal()
                            activity.runOnUiThread {
                                try {
                                    events.success(snapshot)
                                } catch (_: Throwable) {
                                }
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
                    } catch (_: Throwable) {
                    }
                }

                override fun onCancel(arguments: Any?) {
                    unregisterNetworkCallback()
                }
            })
        }
    }

    private fun unregisterNetworkCallback() {
        val cb = networkCallback ?: return
        networkCallback = null
        try {
            val cm = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            cm?.unregisterNetworkCallback(cb)
        } catch (_: Throwable) {
        }
    }

    private fun configureDeviceControlsChannel(messenger: BinaryMessenger) {
        deviceControlsChannel = MethodChannel(messenger, DEVICE_CONTROLS_CHANNEL).also { dcChannel ->
            dcChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAndroidTv" -> result.success(isAndroidTvInternal())
                    "getMediaVolume" -> result.success(getMediaVolumeInternal())
                    "setMediaVolume" ->
                        result.success(setMediaVolumeInternal(call.argument<Number>("volume")?.toDouble()))
                    "getBatteryStatus" -> result.success(getBatteryStatusInternal())
                    "requestNotificationPermission" -> requestNotificationPermissionInternal(result)
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun configureMediaSessionChannel(messenger: BinaryMessenger) {
        mediaSessionChannel = MethodChannel(messenger, MEDIA_SESSION_CHANNEL).also { msChannel ->
            FiraMediaPlaybackService.setActionListener { actionType, extras ->
                notifyMediaSessionAction(actionType, extras)
            }
            msChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "startSession" -> result.success(
                        FiraMediaPlaybackService.startOrUpdateSession(
                            context = activity,
                            title = call.argument<String>("title") ?: "Fira Player",
                            subtitle = call.argument<String>("subtitle"),
                            durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0L,
                            artworkPath = call.argument<String>("artworkPath"),
                            backgroundAudioEnabled = call.argument<Boolean>("backgroundAudioEnabled") ?: true,
                            isPlaying = call.argument<Boolean>("isPlaying") ?: true,
                            positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L,
                            speed = call.argument<Number>("speed")?.toFloat() ?: 1.0f,
                            canSkipNext = call.argument<Boolean>("canSkipNext") ?: false,
                            canSkipPrev = call.argument<Boolean>("canSkipPrev") ?: false,
                            artworkUrl = call.argument<String>("artworkUrl"),
                        ),
                    )

                    "updatePlaybackState" -> result.success(
                        FiraMediaPlaybackService.updatePlaybackState(
                            context = activity,
                            isPlaying = call.argument<Boolean>("isPlaying") ?: false,
                            positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L,
                            speed = call.argument<Number>("speed")?.toFloat() ?: 1.0f,
                            canSkipNext = call.argument<Boolean>("canSkipNext") ?: false,
                            canSkipPrev = call.argument<Boolean>("canSkipPrev") ?: false,
                            durationMs = call.argument<Number>("durationMs")?.toLong(),
                            title = call.argument<String>("title"),
                            subtitle = call.argument<String>("subtitle"),
                            artworkPath = call.argument<String>("artworkPath"),
                            backgroundAudioEnabled = call.argument<Boolean>("backgroundAudioEnabled"),
                            artworkUrl = call.argument<String>("artworkUrl"),
                        ),
                    )

                    "setBackgroundAudioEnabled" -> result.success(
                        FiraMediaPlaybackService.setBackgroundAudioEnabled(
                            activity,
                            call.argument<Boolean>("enabled") ?: false,
                        ),
                    )

                    "stopSession" -> result.success(FiraMediaPlaybackService.stopSession(activity))

                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun configureFrameRateChannel(messenger: BinaryMessenger) {
        frameRateChannel = MethodChannel(messenger, FRAME_RATE_CHANNEL).also { frChannel ->
            frChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "matchFrameRate" -> {
                        val fps = call.argument<Number>("fps")?.toDouble() ?: 0.0
                        val allowNonSeamless = call.argument<Boolean>("allowNonSeamless") ?: false
                        result.success(frameRateController.matchFrameRate(fps, allowNonSeamless))
                    }

                    "restoreDefaultFrameRate" ->
                        result.success(frameRateController.restoreDefaultFrameRate())

                    "getDisplayRefreshCapabilities" ->
                        result.success(frameRateController.getDisplayRefreshCapabilities())

                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun getScreenBrightnessInternal(): Double {
        return try {
            val current = activity.window.attributes.screenBrightness
            if (current >= 0f) {
                current.toDouble().coerceIn(0.01, 1.0)
            } else {
                val sys = Settings.System.getInt(
                    activity.contentResolver,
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
            activity.runOnUiThread {
                try {
                    val attrs = activity.window.attributes
                    attrs.screenBrightness = if (value == null || value < 0f) {
                        WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    } else {
                        value.coerceIn(0.01f, 1.0f)
                    }
                    activity.window.attributes = attrs
                } catch (_: Throwable) {
                }
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun isActiveNetworkMeteredInternal(): Boolean {
        return try {
            val cm = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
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
            val cm = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return mapOf("connectionType" to "unknown", "metered" to false, "away" to false)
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
            mapOf(
                "connectionType" to connectionType,
                "metered" to metered,
                "away" to (connectionType == "cellular"),
            )
        } catch (_: Throwable) {
            mapOf("connectionType" to "unknown", "metered" to false, "away" to false)
        }
    }

    private fun isAndroidTvInternal(): Boolean {
        return try {
            val uiModeManager = activity.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
            val isTvMode = uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
            val hasLeanback = activity.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
            isTvMode || hasLeanback
        } catch (_: Throwable) {
            false
        }
    }

    private fun getMediaVolumeInternal(): Double {
        return try {
            val am = activity.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0.5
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
            val am = activity.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
            val clamped = requested.coerceIn(0.0, 1.0)
            val maxVol = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            val minVol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                am.getStreamMinVolume(AudioManager.STREAM_MUSIC)
            } else {
                0
            }
            val span = (maxVol - minVol).coerceAtLeast(1)
            val targetIndex = (minVol + (clamped * span).roundToInt()).coerceIn(minVol, maxVol)
            am.setStreamVolume(AudioManager.STREAM_MUSIC, targetIndex, 0)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun getBatteryStatusInternal(): Map<String, Any> {
        return try {
            val bm = activity.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            val sticky = try {
                activity.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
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
            mapOf("level" to safeLevel, "charging" to charging)
        } catch (_: Throwable) {
            mapOf("level" to 100, "charging" to false)
        }
    }

    private fun requestNotificationPermissionInternal(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        val perm = Manifest.permission.POST_NOTIFICATIONS
        if (ContextCompat.checkSelfPermission(activity, perm) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        pendingNotificationPermissionResult?.success(false)
        pendingNotificationPermissionResult = result
        try {
            ActivityCompat.requestPermissions(activity, arrayOf(perm), NOTIFICATION_PERMISSION_REQ_CODE)
        } catch (_: Throwable) {
            pendingNotificationPermissionResult = null
            result.success(false)
        }
    }
}
