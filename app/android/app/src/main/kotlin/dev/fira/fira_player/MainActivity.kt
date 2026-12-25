package dev.fira.fira_player

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.Display
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "dev.fira.player/updater"
        private const val SNIFFER_CHANNEL = "dev.fira.player/sniffer"
        private const val STORAGE_CHANNEL = "dev.fira.player/storage"
        private const val PLATFORM_CHANNEL = "dev.fira.player/platform"
        private const val MEDIA_PERMISSION_REQ_CODE = 9410
    }

    private var webViewSniffer: WebViewSniffer? = null
    private var pendingStoragePermissionResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Register JavaVM and applicationContext for Rust JNI (CredentialCipher & ndk-context)
        // and bootstrap Android BD-J process env vars (JAVA_HOME / LIBBLURAY_CP / _JAVA_OPTIONS)
        // before Dart or MediaKit loads libmpv.so.
        System.loadLibrary("fira_bridge")
        initRustAndroidContext(applicationContext)
        BlurayAndroidRuntime.bootstrapEnvironment(applicationContext)
        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
    }

    /// Selects the highest supported refresh-rate Display.Mode matching the current
    /// physical display dimensions (90Hz / 120Hz / 144Hz) so Flutter does not stay
    /// locked at 60Hz on high-refresh Android phones.
    private fun enableHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val currentDisplay: Display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display ?: windowManager.defaultDisplay
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return
            val activeMode = currentDisplay.mode ?: return
            val bestMode = currentDisplay.supportedModes
                .filter {
                    it.physicalWidth == activeMode.physicalWidth &&
                        it.physicalHeight == activeMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate } ?: return
            if (bestMode.modeId != activeMode.modeId && bestMode.refreshRate > activeMode.refreshRate) {
                val attrs = window.attributes
                attrs.preferredDisplayModeId = bestMode.modeId
                window.attributes = attrs
            }
        } catch (_: Throwable) {
            // Never fail Activity launch if OEM display mode API misbehaves.
        }
    }

    private external fun initRustAndroidContext(context: Context)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PLATFORM_CHANNEL,
        ).setMethodCallHandler { call, result ->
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

                else -> result.notImplemented()
            }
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

    override fun onDestroy() {
        pendingStoragePermissionResult?.success(false)
        pendingStoragePermissionResult = null
        webViewSniffer?.cancel()
        webViewSniffer = null
        super.onDestroy()
    }
}
