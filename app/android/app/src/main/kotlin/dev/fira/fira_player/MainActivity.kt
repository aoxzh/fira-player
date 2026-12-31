// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.annotation.TargetApi
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine

/**
 * Android Activity entry point for Fira Player.
 *
 * Delegates:
 * - Exclusive hardware video surface ownership, window color mode, PiP, and
 *   configuration lifecycle to [FiraVideoSurfaceCoordinator]
 * - Picture-in-Picture controls & parameters to [FiraPipController]
 * - Incoming media/deep-link intents & external player launches to
 *   [FiraIncomingIntentHandler]
 * - Flutter MethodChannel/EventChannel wiring to [FiraMainActivityChannels]
 */
class MainActivity : FlutterActivity() {
    private var frameRateController: FiraFrameRateController? = null
    private var videoSurfaceCoordinator: FiraVideoSurfaceCoordinator? = null
    private var pipController: FiraPipController? = null
    private var intentHandler: FiraIncomingIntentHandler? = null
    private var channels: FiraMainActivityChannels? = null
    private var lanDiscoveryLockPlugin: FiraLanDiscoveryLockPlugin? = null
    private var isActivityStarted: Boolean = false

    private external fun initRustAndroidContext(context: Context)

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

        val coordinator = ensureVideoSurfaceCoordinator()
        ensureFrameRateController(coordinator).enableHighRefreshRate()
        ensureIntentHandler().captureIncomingViewIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        ensureIntentHandler().captureIncomingViewIntent(intent)
    }

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode {
        // Transparent FlutterSurfaceView allows hardware 10-bit HDR / Dolby Vision
        // SurfaceViews (Media3 or libmpv HDR) to composite beneath Flutter's OSD.
        return FlutterActivityLaunchConfigs.BackgroundMode.transparent
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val coordinator = ensureVideoSurfaceCoordinator()
        val afr = ensureFrameRateController(coordinator)
        val intents = ensureIntentHandler()
        val pip = ensurePipController(coordinator)
        val registry = FiraMainActivityChannels(
            activity = this,
            surfaceCoordinator = coordinator,
            frameRateController = afr,
            pipController = pip,
            intentHandler = intents,
        ).also { channels = it }
        registry.attach(flutterEngine)
        lanDiscoveryLockPlugin?.detach()
        lanDiscoveryLockPlugin = FiraLanDiscoveryLockPlugin(applicationContext).also {
            it.attach(flutterEngine)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        lanDiscoveryLockPlugin?.detach()
        lanDiscoveryLockPlugin = null
        channels?.detach(isDestroy = false)
        channels = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        pipController?.onUserLeaveHint()
    }

    @TargetApi(Build.VERSION_CODES.O)
    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipController?.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
            ?: videoSurfaceCoordinator?.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        // On Android 12+, dismissing PiP via the close button often delivers onStop()
        // while isInPictureInPictureMode is still true, then invokes this callback with
        // false while the Activity is stopped. Pause cleanly if background audio is off.
        if (!isInPictureInPictureMode && !isActivityStarted) {
            pausePlaybackIfBackgroundAudioDisallowed()
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        videoSurfaceCoordinator?.onConfigurationChanged(newConfig)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (channels?.handleRequestPermissionsResult(requestCode, grantResults) == true) {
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
        videoSurfaceCoordinator?.onActivityResume()
        frameRateController?.onActivityResume()
    }

    override fun onPause() {
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        videoSurfaceCoordinator?.onActivityPause(inPip)
        super.onPause()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        videoSurfaceCoordinator?.onTrimMemory(level)
        FiraMediaPlaybackService.onMemoryPressure(level)
    }

    override fun onStop() {
        super.onStop()
        isActivityStarted = false
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (!inPip) {
            pausePlaybackIfBackgroundAudioDisallowed()
        }
    }

    override fun onDestroy() {
        if (isFinishing) {
            frameRateController?.restoreDefaultFrameRate()
            FiraMediaPlaybackService.stopSession(this)
        }
        lanDiscoveryLockPlugin?.detach()
        lanDiscoveryLockPlugin = null
        channels?.detach(isDestroy = true)
        channels = null
        videoSurfaceCoordinator?.disposeAll()
        intentHandler?.shutdownExecutor()
        super.onDestroy()
    }

    private fun ensureVideoSurfaceCoordinator(): FiraVideoSurfaceCoordinator {
        return videoSurfaceCoordinator ?: FiraVideoSurfaceCoordinator(
            activity = this,
            onVideoSurfaceRecreated = { frameRateController?.reapplyVideoSurfaceFrameRate() },
        ).also { videoSurfaceCoordinator = it }
    }

    private fun ensureFrameRateController(
        coordinator: FiraVideoSurfaceCoordinator,
    ): FiraFrameRateController {
        return frameRateController ?: FiraFrameRateController(
            activity = this,
            videoSurfaceProvider = { coordinator.activeVideoSurfaceView },
        ).also { frameRateController = it }
    }

    private fun ensureIntentHandler(): FiraIncomingIntentHandler {
        return intentHandler ?: FiraIncomingIntentHandler(this).also { intentHandler = it }
    }

    private fun ensurePipController(
        coordinator: FiraVideoSurfaceCoordinator,
    ): FiraPipController {
        return pipController ?: FiraPipController(
            activity = this,
            surfaceCoordinator = coordinator,
            onPipAction = { controlType -> channels?.notifyPipAction(controlType) },
            onPipModeChanged = { inPip -> channels?.notifyPipModeChanged(inPip) },
        ).also { pipController = it }
    }

    private fun pausePlaybackIfBackgroundAudioDisallowed() {
        if (isChangingConfigurations) return
        if (FiraMediaPlaybackService.isBackgroundAudioEnabled()) return

        val media3Paused = channels?.media3Controller?.pauseIfPlaying() == true
        val pip = pipController
        val shouldNotify = media3Paused ||
            FiraMediaPlaybackService.isCurrentlyPlaying() ||
            (pip?.autoPipEnabled == true && pip.pipIsPlaying)
        if (shouldNotify) {
            pip?.pipIsPlaying = false
            channels?.notifyMediaSessionAction("pause", emptyMap())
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
        }
    }
}
