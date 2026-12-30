// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.app.Activity
import android.content.pm.ActivityInfo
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
 * Uses [MediaKitAndroidHelper.newGlobalObjectRef] to hand a JNI global ref of
 * the active [Surface] to `libmpv --wid`, and delays
 * [MediaKitAndroidHelper.deleteGlobalObjectRef] by 5 seconds after surface loss
 * or detach so `libmpv`'s video output thread never dereferences a freed ref.
 */
class FiraMpvHdrSurfaceController(
    private val activity: Activity,
    private val onBeforeAttach: (() -> Unit)? = null,
    private val shouldRestoreFlutterZOrder: (() -> Boolean)? = null,
    private val onVideoSurfaceRecreated: (() -> Unit)? = null,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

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
    private var previousColorMode: Int? = null

    val isAttached: Boolean
        get() = attached

    val activeVideoSurfaceView: SurfaceView?
        get() = surfaceView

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
            "getState" -> runOnMain {
                result.success(buildStateMap())
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResume() {
        if (!attached) return
        val sv = surfaceView ?: return
        val container = surfaceContainer ?: return
        try {
            applyWindowColorMode()
            FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(sv)
            val contentView = activity.findViewById<ViewGroup>(android.R.id.content)
            if (contentView != null) {
                FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(contentView, container)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "onActivityResume warning: ${t.message}")
        }
    }

    fun onActivityPause(isInPip: Boolean) {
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
            onActivityResume()
            return buildStateMap()
        }

        return try {
            onBeforeAttach?.invoke()
            val contentView = activity.findViewById<ViewGroup>(android.R.id.content)
                ?: return buildStateMap()

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                if (previousColorMode == null) {
                    previousColorMode = activity.window.colorMode
                }
                hdrColorModeActive = true
                applyWindowColorMode()
            } else {
                hdrColorModeActive = false
            }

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
            FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(sv)

            val holderCallback = object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) {
                    if (!attached) return
                    val activeSv = surfaceView ?: return
                    val activeContainer = surfaceContainer
                    FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(activeSv)
                    val rootContent = activity.findViewById<ViewGroup>(android.R.id.content)
                    if (rootContent != null && activeContainer != null) {
                        FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(rootContent, activeContainer)
                    }

                    val surface = holder.surface
                    releaseCurrentWid()
                    emittedSurfaceReadyForWid = 0L
                    val newRef = if (surface != null) acquireGlobalRef(surface) else 0L
                    currentWidLong = newRef
                    val frame = holder.surfaceFrame
                    surfaceWidthPx = frame?.width()?.takeIf { it > 0 } ?: activeSv.width.coerceAtLeast(0)
                    surfaceHeightPx = frame?.height()?.takeIf { it > 0 } ?: activeSv.height.coerceAtLeast(0)
                    onVideoSurfaceRecreated?.invoke()
                    emitSurfaceReadyIfPossible()
                }

                override fun surfaceChanged(
                    holder: SurfaceHolder,
                    format: Int,
                    width: Int,
                    height: Int,
                ) {
                    if (!attached) return
                    val activeContainer = surfaceContainer
                    val rootContent = activity.findViewById<ViewGroup>(android.R.id.content)
                    if (rootContent != null && activeContainer != null) {
                        FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(rootContent, activeContainer)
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
                    if (!hadActiveWid) return
                    // Dispatch `surfaceDestroyed` synchronously over EventChannel
                    // (which crosses JNI directly onto Flutter's Dart UI thread
                    // without re-entering Android's main looper) so Dart can issue
                    // libmpv `vo=null`/`wid=0` over FFI immediately.
                    //
                    // Main-thread deadlock is impossible because we never block
                    // Android's main thread (e.g., via CountDownLatch) waiting for
                    // a Dart->Kotlin MethodChannel ack: `MediaKitAndroidHelper`
                    // has no direct JNI `vo=null` hook, and Flutter's default
                    // MethodChannel delivers on `Looper.getMainLooper()`, so
                    // awaiting it inside `surfaceDestroyed` would deadlock the UI
                    // thread. Instead, libmpv's Vulkan backend retains its own
                    // `ANativeWindow` reference (`ANativeWindow_fromSurface`) and
                    // `releaseCurrentWid()` defers `deleteGlobalObjectRef` by 5s
                    // (matching `media_kit_video`'s `VideoOutput.onSurfaceCleanup`)
                    // so `vo=null`/`wid=0` completes cleanly without use-after-free.
                    emitEvent(mapOf("type" to "surfaceDestroyed"))
                    releaseCurrentWid()
                }
            }

            sv.holder.addCallback(holderCallback)
            container.addView(sv)

            // Publish view references and attached state BEFORE addView() so a
            // synchronous SurfaceHolder.Callback.surfaceCreated() does not return
            // early or miss `onVideoSurfaceRecreated`.
            surfaceContainer = container
            surfaceView = sv
            surfaceHolderCallback = holderCallback
            attached = true

            // Insert at index 0 beneath Flutter's transparent FlutterSurfaceView.
            contentView.addView(container, 0)
            FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(contentView, container)

            // Guard against leaking a GlobalRef if addView() already fired
            // surfaceCreated() synchronously and populated `currentWidLong`.
            if (currentWidLong == 0L) {
                val existingSurface = sv.holder?.surface
                if (existingSurface != null && existingSurface.isValid) {
                    currentWidLong = acquireGlobalRef(existingSurface)
                    val frame = sv.holder?.surfaceFrame
                    surfaceWidthPx = frame?.width()?.takeIf { it > 0 } ?: sv.width.coerceAtLeast(0)
                    surfaceHeightPx = frame?.height()?.takeIf { it > 0 } ?: sv.height.coerceAtLeast(0)
                    if (currentWidLong != 0L) {
                        onVideoSurfaceRecreated?.invoke()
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
            previousColorMode != null
        if (!hadState) return

        val hadActiveWid = currentWidLong != 0L
        attached = false
        emittedSurfaceReadyForWid = 0L
        surfaceWidthPx = 0
        surfaceHeightPx = 0
        hdrColorModeActive = false

        // When teardown is initiated natively (e.g., Media3 `onBeforeAttach`,
        // `MainActivity.onDestroy`, or attach failure rollback), notify Dart
        // before removing the SurfaceView so libmpv executes `vo=null`/`wid=0`.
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

        val contentView = activity.findViewById<ViewGroup>(android.R.id.content)
        if (contentView != null) {
            if (container != null) {
                try {
                    contentView.removeView(container)
                } catch (_: Throwable) {
                }
            }
            if (shouldRestoreFlutterZOrder?.invoke() != false) {
                FiraFlutterOverlayHelper.restoreFlutterZOrder(contentView)
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            previousColorMode?.let { prev ->
                try {
                    activity.window.colorMode = prev
                } catch (_: Throwable) {
                }
            }
            previousColorMode = null
        }
    }

    private fun setHdrColorModeInternal(enabled: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            hdrColorModeActive = false
            return false
        }
        return try {
            if (previousColorMode == null) {
                previousColorMode = activity.window.colorMode
            }
            hdrColorModeActive = enabled
            applyWindowColorMode()
            true
        } catch (t: Throwable) {
            Log.w(TAG, "setHdrColorMode($enabled) failed", t)
            false
        }
    }

    private fun applyWindowColorMode() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val target = if (hdrColorModeActive) {
            ActivityInfo.COLOR_MODE_HDR
        } else {
            previousColorMode ?: ActivityInfo.COLOR_MODE_DEFAULT
        }
        if (activity.window.colorMode != target) {
            activity.window.colorMode = target
        }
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
