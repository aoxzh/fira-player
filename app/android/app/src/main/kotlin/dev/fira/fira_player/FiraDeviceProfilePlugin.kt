package dev.fira.fira_player

import android.app.ActivityManager
import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Exposes Android device memory and TV form-factor telemetry to Flutter over
 * [METHOD_CHANNEL] (`dev.fira.player/device_profile`) so Dart can right-size
 * `ImageCache`, `libmpv` demuxer buffers, and GPU scalers on low-RAM Android
 * TV sticks and boxes.
 */
class FiraDeviceProfilePlugin(
    private val context: Context,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "FiraDeviceProfilePlugin"
        const val METHOD_CHANNEL = "dev.fira.player/device_profile"

        /**
         * Registers this plugin on the provided Flutter [BinaryMessenger].
         * Intended to be called once from `MainActivity.configureFlutterEngine`.
         */
        fun register(messenger: BinaryMessenger, context: Context): MethodChannel {
            val channel = MethodChannel(messenger, METHOD_CHANNEL)
            channel.setMethodCallHandler(FiraDeviceProfilePlugin(context.applicationContext))
            return channel
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDeviceProfile", "probeDeviceProfile" -> {
                try {
                    result.success(probeDeviceProfile())
                } catch (t: Throwable) {
                    Log.w(TAG, "probeDeviceProfile failed", t)
                    result.success(fallbackPayload())
                }
            }
            else -> result.notImplemented()
        }
    }

    fun probeDeviceProfile(): Map<String, Any?> {
        val am = try {
            context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        } catch (_: Throwable) {
            null
        }

        val memInfo = ActivityManager.MemoryInfo()
        var totalRamMb = 0L
        var availRamMb = 0L
        if (am != null) {
            try {
                am.getMemoryInfo(memInfo)
                totalRamMb = (memInfo.totalMem / (1024L * 1024L)).coerceAtLeast(0L)
                availRamMb = (memInfo.availMem / (1024L * 1024L)).coerceAtLeast(0L)
            } catch (_: Throwable) {
            }
        }

        val isLowRam = try {
            am?.isLowRamDevice == true
        } catch (_: Throwable) {
            false
        }

        val isTv = detectIsTv()
        val primaryAbi = try {
            Build.SUPPORTED_ABIS.firstOrNull().orEmpty()
        } catch (_: Throwable) {
            ""
        }
        val manufacturer = (Build.MANUFACTURER ?: "").trim()
        val rawModel = (Build.MODEL ?: "").trim()
        val model = when {
            manufacturer.isEmpty() -> rawModel
            rawModel.isEmpty() -> manufacturer
            rawModel.startsWith(manufacturer, ignoreCase = true) -> rawModel
            else -> "$manufacturer $rawModel"
        }

        return mapOf(
            "probed" to true,
            "isTv" to isTv,
            "totalRamMb" to totalRamMb,
            "availRamMb" to availRamMb,
            "isLowRam" to isLowRam,
            "primaryAbi" to primaryAbi,
            "sdkInt" to Build.VERSION.SDK_INT,
            "model" to model,
        )
    }

    @Suppress("DEPRECATION")
    private fun detectIsTv(): Boolean {
        try {
            val uiMode = context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
            if (uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) {
                return true
            }
        } catch (_: Throwable) {
        }
        try {
            val pm = context.packageManager
            if (pm != null &&
                (pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
                    pm.hasSystemFeature(PackageManager.FEATURE_TELEVISION))
            ) {
                return true
            }
        } catch (_: Throwable) {
        }
        return false
    }

    private fun fallbackPayload(): Map<String, Any?> = mapOf(
        "probed" to false,
        "isTv" to false,
        "totalRamMb" to 0L,
        "availRamMb" to 0L,
        "isLowRam" to false,
        "primaryAbi" to "",
        "sdkInt" to Build.VERSION.SDK_INT,
        "model" to (Build.MODEL ?: ""),
    )
}
