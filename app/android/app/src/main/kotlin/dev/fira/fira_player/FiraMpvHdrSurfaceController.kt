// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.app.Activity
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.ViewGroup
import android.widget.FrameLayout
import com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Manages a dedicated hardware [SurfaceView] underlay beneath Flutter's
 * transparent UI layer so `libmpv` (`vo=gpu-next`, `gpu-api=vulkan`,
 * `target-colorspace-hint=yes`) can present true 10-bit HDR10 BT.2020 PQ output
 * directly to SurfaceFlinger without going through `media_kit_video`'s 8-bit
 * `SurfaceTextureEntry` pipeline.
 *
 * Delegates exclusive video surface ownership, Flutter overlay Z-order, and
 * Activity window color mode (`HDR` / `WIDE_COLOR_GAMUT` / `DEFAULT`) to
 * [FiraVideoSurfaceCoordinator].
 */
class FiraMpvHdrSurfaceController(
    private val activity: Activity,
    private val surfaceCoordinator: FiraVideoSurfaceCoordinator,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, FiraVideoSurfaceOwner {

    companion object {
        private const val TAG = "FiraMpvHdrSurface"
        const val METHOD_CHANNEL = "dev.fira.player/mpv_hdr_surface"
        const val EVENT_CHANNEL = "dev.fira.player/mpv_hdr_surface_events"
        private const val GLOBAL_REF_DELETE_DELAY_MS = 5_000L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private var surfaceContainer: FrameLayout? = null
    private var surfaceView: SurfaceView? = null
    private var surfaceHolderCallback: SurfaceHolder.Callback? = null

    private var currentWidLong: Long = 0L
    private var emittedSurfaceReadyForWid: Long = 0L
    private var surfaceWidthPx: Int = 0
    private var surfaceHeightPx: Int = 0
    private var attached: Boolean = false
    private var hdrColorModeActive: Boolean = false

    init {
        surfaceCoordinator.registerOwner(this)
    }

    override val surfaceBackend: FiraVideoSurfaceBackend
        get() = FiraVideoSurfaceBackend.MPV_HDR

    override val activeVideoSurfaceView: SurfaceView?
        get() = surfaceView

    override val activeSurfaceContainer: ViewGroup?
        get() = surfaceContainer

    val isAttached: Boolean
        get() = attached

    override fun onSurfaceOwnershipRevoked() {
        runOnMain {
            detachInternal(emitSurfaceDestroyed = true)
        }
    }

    override fun onCoordinatorPause(isInPip: Boolean) {
        // Leave surface lifecycle to SurfaceHolder.Callback.surfaceDestroyed so
        // PiP and multi-window transitions do not tear down libmpv prematurely.
        if (!isInPip && attached) {
            val holderSurface = surfaceView?.holder?.surface
            if (holderSurface == null || !holderSurface.isValid) {
                if (currentWidLong != 0L) {
                    emittedSurfaceReadyForWid = 0L
                    surfaceWidthPx = 0
                    surfaceHeightPx = 0
                    emitEvent(mapOf("type" to "surfaceDestroyed"))
                    releaseCurrentWid()
                }
            }
        }
    }

    override fun onCoordinatorPipModeChanged(isInPip: Boolean, newConfig: Configuration?) {
        // Coordinator already re-asserted Z-order & color mode; keep SurfaceView intact.
    }

    override fun onCoordinatorConfigurationChanged(newConfig: Configuration) {
        // Coordinator already re-asserted Z-order & color mode; SurfaceHolder.surfaceChanged
        // notifies Dart of updated dimensions automatically.
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        if (events != null &&
            attached &&
            currentWidLong != 0L &&
            surfaceWidthPx > 0 &&
            surfaceHeightPx > 0 &&
            emittedSurfaceReadyForWid != currentWidLong
        ) {
            emittedSurfaceReadyForWid = currentWidLong
            emitEvent(
                mapOf(
                    "type" to "surfaceReady",
                    "wid" to currentWidLong,
                    "width" to surfaceWidthPx,
                    "height" to surfaceHeightPx,
                ),
            )
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "attach" -> runOnMain {
                result.success(attachInternal())
            }

            "detach", "dispose" -> runOnMain {
                detachInternal(emitSurfaceDestroyed = false)
                result.success(true)
            }

            "setHdrColorMode" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                runOnMain {
                    result.success(setHdrColorModeInternal(enabled))
                }
            }

            "setWindowColorMode" -> {
                val modeName = call.argument<String>("mode")?.trim()?.lowercase().orEmpty()
                val mode = when (modeName) {
                    "hdr" -> FiraWindowColorMode.HDR
                    "wide_color_gamut", "wide" -> FiraWindowColorMode.WIDE_COLOR_GAMUT
                    else -> FiraWindowColorMode.DEFAULT
                }
                runOnMain {
                    val ok = surfaceCoordinator.setWindowColorMode(FiraVideoSurfaceBackend.MPV_HDR, mode)
                    hdrColorModeActive = ok && mode == FiraWindowColorMode.HDR
                    result.success(ok)
                }
            }

            "getState" -> runOnMain {
                result.success(buildStateMap())
            }

            else -> result.notImplemented()
        }
    }

    fun dispose() {
        runOnMain {
            detachInternal(emitSurfaceDestroyed = true)
        }
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    private fun buildStateMap(): Map<String, Any?> = mapOf(
        "attached" to attached,
        "wid" to currentWidLong,
        "width" to surfaceWidthPx,
        "height" to surfaceHeightPx,
        "hdrColorModeActive" to hdrColorModeActive,
    )

    private fun attachInternal(): Map<String, Any?> {
        if (attached && surfaceContainer != null && surfaceView != null) {
            surfaceCoordinator.onActivityResume()
            return buildStateMap()
        }

        return try {
            val initialColorMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                FiraWindowColorMode.HDR
            } else {
                FiraWindowColorMode.DEFAULT
            }
            if (!surfaceCoordinator.acquireBackend(FiraVideoSurfaceBackend.MPV_HDR, initialColorMode)) {
                return buildStateMap()
            }
            hdrColorModeActive = initialColorMode == FiraWindowColorMode.HDR

            val container = FrameLayout(activity).apply {
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                )
                setBackgroundColor(Color.BLACK)
                clipChildren = true
            }

            val sv = SurfaceView(activity).apply {
                layoutParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                )
            }

            val holderCallback = object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) {
                    if (!attached) return
                    val activeSv = surfaceView ?: return
                    if (!surfaceCoordinator.onSurfaceCreated(
                            FiraVideoSurfaceBackend.MPV_HDR,
                            activeSv,
                            surfaceContainer,
                        )
                    ) {
                        return
                    }

                    val surface = holder.surface
                    releaseCurrentWid()
                    emittedSurfaceReadyForWid = 0L
                    val newRef = if (surface != null) acquireGlobalRef(surface) else 0L
                    currentWidLong = newRef
                    val frame = holder.surfaceFrame
                    surfaceWidthPx = frame?.width()?.takeIf { it > 0 } ?: activeSv.width.coerceAtLeast(0)
                    surfaceHeightPx = frame?.height()?.takeIf { it > 0 } ?: activeSv.height.coerceAtLeast(0)
                    emitSurfaceReadyIfPossible()
                }

                override fun surfaceChanged(
                    holder: SurfaceHolder,
                    format: Int,
                    width: Int,
                    height: Int,
                ) {
                    if (!attached) return
                    if (!surfaceCoordinator.onSurfaceChanged(
                            FiraVideoSurfaceBackend.MPV_HDR,
                            surfaceView,
                            surfaceContainer,
                        )
                    ) {
                        return
                    }
                    if (currentWidLong == 0L) {
                        val surface = holder.surface
                        if (surface != null && surface.isValid) {
                            currentWidLong = acquireGlobalRef(surface)
                            emittedSurfaceReadyForWid = 0L
                        }
                    }
                    surfaceWidthPx = width.coerceAtLeast(0)
                    surfaceHeightPx = height.coerceAtLeast(0)
                    if (currentWidLong != 0L && surfaceWidthPx > 0 && surfaceHeightPx > 0) {
                        if (emittedSurfaceReadyForWid != currentWidLong) {
                            emitSurfaceReadyIfPossible()
                        } else {
                            emitEvent(
                                mapOf(
                                    "type" to "surfaceChanged",
                                    "wid" to currentWidLong,
                                    "width" to surfaceWidthPx,
                                    "height" to surfaceHeightPx,
                                ),
                            )
                        }
                    }
                }

                override fun surfaceDestroyed(holder: SurfaceHolder) {
                    val hadActiveWid = currentWidLong != 0L
                    emittedSurfaceReadyForWid = 0L
                    surfaceWidthPx = 0
                    surfaceHeightPx = 0
                    surfaceCoordinator.onSurfaceDestroyed(FiraVideoSurfaceBackend.MPV_HDR)
                    if (!hadActiveWid) return
                    emitEvent(mapOf("type" to "surfaceDestroyed"))
                    releaseCurrentWid()
                }
            }

            sv.holder.addCallback(holderCallback)
            container.addView(sv)

            // Publish view references and attached state BEFORE attachSurfaceContainer() so a
            // synchronous SurfaceHolder.Callback.surfaceCreated() does not return early.
            surfaceContainer = container
            surfaceView = sv
            surfaceHolderCallback = holderCallback
            attached = true

            if (!surfaceCoordinator.attachSurfaceContainer(FiraVideoSurfaceBackend.MPV_HDR, container, sv)) {
                detachInternal(emitSurfaceDestroyed = true)
                return buildStateMap()
            }

            // Guard against leaking a GlobalRef if addView() already fired surfaceCreated() synchronously.
            if (currentWidLong == 0L) {
                val existingSurface = sv.holder?.surface
                if (existingSurface != null && existingSurface.isValid) {
                    currentWidLong = acquireGlobalRef(existingSurface)
                    val frame = sv.holder?.surfaceFrame
                    surfaceWidthPx = frame?.width()?.takeIf { it > 0 } ?: sv.width.coerceAtLeast(0)
                    surfaceHeightPx = frame?.height()?.takeIf { it > 0 } ?: sv.height.coerceAtLeast(0)
                    if (currentWidLong != 0L) {
                        surfaceCoordinator.notifyVideoSurfaceRecreated(FiraVideoSurfaceBackend.MPV_HDR)
                        emitSurfaceReadyIfPossible()
                    }
                }
            }

            buildStateMap()
        } catch (t: Throwable) {
            Log.e(TAG, "attachInternal failed", t)
            detachInternal(emitSurfaceDestroyed = true)
            buildStateMap()
        }
    }

    private fun detachInternal(emitSurfaceDestroyed: Boolean) {
        val hadState = attached ||
            surfaceContainer != null ||
            surfaceView != null ||
            currentWidLong != 0L ||
            hdrColorModeActive
        if (!hadState) return

        val hadActiveWid = currentWidLong != 0L
        attached = false
        emittedSurfaceReadyForWid = 0L
        surfaceWidthPx = 0
        surfaceHeightPx = 0
        hdrColorModeActive = false

        if (emitSurfaceDestroyed && hadActiveWid) {
            emitEvent(mapOf("type" to "surfaceDestroyed"))
        }

        releaseCurrentWid()

        val cb = surfaceHolderCallback
        surfaceHolderCallback = null
        val sv = surfaceView
        if (cb != null && sv != null) {
            try {
                sv.holder.removeCallback(cb)
            } catch (_: Throwable) {
            }
        }

        val container = surfaceContainer
        surfaceContainer = null
        surfaceView = null

        surfaceCoordinator.releaseBackend(FiraVideoSurfaceBackend.MPV_HDR, container)
    }

    private fun setHdrColorModeInternal(enabled: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            hdrColorModeActive = false
            return false
        }
        val mode = if (enabled) FiraWindowColorMode.HDR else FiraWindowColorMode.DEFAULT
        val applied = surfaceCoordinator.setWindowColorMode(FiraVideoSurfaceBackend.MPV_HDR, mode)
        hdrColorModeActive = applied && enabled
        return applied
    }

    private fun acquireGlobalRef(surface: Surface): Long {
        if (!surface.isValid) return 0L
        return try {
            MediaKitAndroidHelper.newGlobalObjectRef(surface)
        } catch (t: Throwable) {
            Log.w(TAG, "MediaKitAndroidHelper.newGlobalObjectRef failed", t)
            0L
        }
    }

    private fun releaseCurrentWid() {
        val oldRef = currentWidLong
        currentWidLong = 0L
        if (oldRef != 0L) {
            mainHandler.postDelayed({
                try {
                    MediaKitAndroidHelper.deleteGlobalObjectRef(oldRef)
                } catch (t: Throwable) {
                    Log.w(TAG, "MediaKitAndroidHelper.deleteGlobalObjectRef($oldRef) failed", t)
                }
            }, GLOBAL_REF_DELETE_DELAY_MS)
        }
    }

    private fun emitSurfaceReadyIfPossible() {
        if (currentWidLong == 0L || surfaceWidthPx <= 0 || surfaceHeightPx <= 0) return
        if (eventSink == null) return
        emittedSurfaceReadyForWid = currentWidLong
        emitEvent(
            mapOf(
                "type" to "surfaceReady",
                "wid" to currentWidLong,
                "width" to surfaceWidthPx,
                "height" to surfaceHeightPx,
            ),
        )
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        val sink = eventSink ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            sink.success(payload)
        } else {
            mainHandler.post { eventSink?.success(payload) }
        }
    }
}
