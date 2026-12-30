// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.app.Activity
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.os.Build
import android.view.SurfaceView
import android.view.ViewGroup

/**
 * Exclusive native hardware video surface backend active beneath Flutter's
 * transparent UI layer.
 */
enum class FiraVideoSurfaceBackend {
    NONE,
    MEDIA3,
    MPV_HDR,
}

/**
 * Requested Activity window color mode managed exclusively by
 * [FiraVideoSurfaceCoordinator].
 */
enum class FiraWindowColorMode {
    DEFAULT,
    WIDE_COLOR_GAMUT,
    HDR,
}

/**
 * Contract implemented by each native Android video surface controller
 * ([FiraMedia3Controller], [FiraMpvHdrSurfaceController]) registered with
 * [FiraVideoSurfaceCoordinator].
 */
interface FiraVideoSurfaceOwner {
    val surfaceBackend: FiraVideoSurfaceBackend
    val activeVideoSurfaceView: SurfaceView?
    val activeSurfaceContainer: ViewGroup?

    /**
     * Called synchronously when a different backend claims exclusive video
     * surface ownership. Implementations must tear down their SurfaceView and
     * release surface resources before returning.
     */
    fun onSurfaceOwnershipRevoked()

    fun onCoordinatorResume() {}
    fun onCoordinatorPause(isInPip: Boolean) {}
    fun onCoordinatorPipModeChanged(isInPip: Boolean, newConfig: Configuration?) {}
    fun onCoordinatorConfigurationChanged(newConfig: Configuration) {}
    fun onCoordinatorTrimMemory(level: Int) {}
}

/**
 * Platform host abstraction so [FiraVideoSurfaceCoordinator] can be exercised
 * cleanly in pure-JVM unit tests without Robolectric.
 */
interface FiraVideoSurfaceHost {
    fun captureBaselineWindowColorMode(): Boolean
    fun applyWindowColorMode(mode: FiraWindowColorMode): Boolean
    fun restoreBaselineWindowColorMode()
    fun attachVideoContainer(container: ViewGroup, surfaceView: SurfaceView): Boolean
    fun removeVideoContainer(container: ViewGroup)
    fun reassertVideoSurfaceOverlay(surfaceView: SurfaceView?, container: ViewGroup?)
    fun restoreFlutterZOrder()
}

/**
 * Production [FiraVideoSurfaceHost] backed by Android [Activity] window color
 * modes and [FiraFlutterOverlayHelper] Z-order composition.
 */
class ActivityFiraVideoSurfaceHost(
    private val activity: Activity,
) : FiraVideoSurfaceHost {
    private var baselineColorMode: Int? = null

    override fun captureBaselineWindowColorMode(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            if (baselineColorMode == null) {
                baselineColorMode = activity.window.colorMode
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun applyWindowColorMode(mode: FiraWindowColorMode): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            val target = when (mode) {
                FiraWindowColorMode.HDR -> ActivityInfo.COLOR_MODE_HDR
                FiraWindowColorMode.WIDE_COLOR_GAMUT -> ActivityInfo.COLOR_MODE_WIDE_COLOR_GAMUT
                FiraWindowColorMode.DEFAULT -> baselineColorMode ?: ActivityInfo.COLOR_MODE_DEFAULT
            }
            if (activity.window.colorMode != target) {
                activity.window.colorMode = target
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun restoreBaselineWindowColorMode() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            baselineColorMode = null
            return
        }
        val prev = baselineColorMode
        baselineColorMode = null
        if (prev != null) {
            try {
                if (activity.window.colorMode != prev) {
                    activity.window.colorMode = prev
                }
            } catch (_: Throwable) {
            }
        }
    }

    override fun attachVideoContainer(container: ViewGroup, surfaceView: SurfaceView): Boolean {
        val contentView = activity.findViewById<ViewGroup>(android.R.id.content) ?: return false
        return try {
            FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(surfaceView)
            if (container.parent !== contentView) {
                (container.parent as? ViewGroup)?.removeView(container)
                contentView.addView(container, 0)
            }
            FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(contentView, container)
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun removeVideoContainer(container: ViewGroup) {
        val contentView = activity.findViewById<ViewGroup>(android.R.id.content) ?: return
        try {
            if (container.parent === contentView) {
                contentView.removeView(container)
            } else {
                (container.parent as? ViewGroup)?.removeView(container)
            }
        } catch (_: Throwable) {
        }
    }

    override fun reassertVideoSurfaceOverlay(surfaceView: SurfaceView?, container: ViewGroup?) {
        val contentView = activity.findViewById<ViewGroup>(android.R.id.content) ?: return
        try {
            if (surfaceView != null) {
                FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(surfaceView)
            }
            if (container != null) {
                FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(contentView, container)
            }
        } catch (_: Throwable) {
        }
    }

    override fun restoreFlutterZOrder() {
        val contentView = activity.findViewById<ViewGroup>(android.R.id.content) ?: return
        try {
            FiraFlutterOverlayHelper.restoreFlutterZOrder(contentView)
        } catch (_: Throwable) {
        }
    }
}

/**
 * Single authoritative coordinator for Android native video surface ownership,
 * window color mode (`DEFAULT` / `WIDE_COLOR_GAMUT` / `HDR`), PiP transitions,
 * configuration/rotation updates, and Flutter overlay Z-order restoration.
 *
 * Guarantees that [FiraVideoSurfaceBackend.MEDIA3] and
 * [FiraVideoSurfaceBackend.MPV_HDR] are strictly mutually exclusive and never
 * fight over `SurfaceView` Z-order, teardown order, or `window.colorMode`.
 */
class FiraVideoSurfaceCoordinator(
    private val host: FiraVideoSurfaceHost,
    private val onVideoSurfaceRecreated: (() -> Unit)? = null,
    private val onVideoSurfaceDestroyed: ((FiraVideoSurfaceBackend) -> Unit)? = null,
) {
    constructor(
        activity: Activity,
        onVideoSurfaceRecreated: (() -> Unit)? = null,
        onVideoSurfaceDestroyed: ((FiraVideoSurfaceBackend) -> Unit)? = null,
    ) : this(
        host = ActivityFiraVideoSurfaceHost(activity),
        onVideoSurfaceRecreated = onVideoSurfaceRecreated,
        onVideoSurfaceDestroyed = onVideoSurfaceDestroyed,
    )

    private val owners = LinkedHashMap<FiraVideoSurfaceBackend, FiraVideoSurfaceOwner>()

    var activeBackend: FiraVideoSurfaceBackend = FiraVideoSurfaceBackend.NONE
        private set

    var activeColorMode: FiraWindowColorMode = FiraWindowColorMode.DEFAULT
        private set

    var isInPipMode: Boolean = false
        private set

    private var isTransitioningBackend: Boolean = false
    private var baselineCaptured: Boolean = false

    val activeVideoSurfaceView: SurfaceView?
        get() = owners[activeBackend]?.activeVideoSurfaceView

    fun registerOwner(owner: FiraVideoSurfaceOwner) {
        if (owner.surfaceBackend == FiraVideoSurfaceBackend.NONE) return
        owners[owner.surfaceBackend] = owner
    }

    fun unregisterOwner(backend: FiraVideoSurfaceBackend) {
        if (backend == FiraVideoSurfaceBackend.NONE) return
        if (activeBackend == backend) {
            releaseBackend(backend, owners[backend]?.activeSurfaceContainer)
        }
        owners.remove(backend)
    }

    /**
     * Claims exclusive video surface ownership for [backend].
     *
     * If a different backend currently owns the surface, its
     * [FiraVideoSurfaceOwner.onSurfaceOwnershipRevoked] callback is invoked
     * synchronously while suppressing intermediate Flutter Z-order and window
     * color-mode flicker.
     */
    fun acquireBackend(
        backend: FiraVideoSurfaceBackend,
        initialColorMode: FiraWindowColorMode = FiraWindowColorMode.DEFAULT,
    ): Boolean {
        if (backend == FiraVideoSurfaceBackend.NONE) return false

        val previousBackend = activeBackend
        if (previousBackend != FiraVideoSurfaceBackend.NONE && previousBackend != backend) {
            val previousOwner = owners[previousBackend]
            isTransitioningBackend = true
            try {
                previousOwner?.onSurfaceOwnershipRevoked()
                // Defensive cleanup if the outgoing owner did not invoke releaseBackend().
                if (activeBackend == previousBackend) {
                    previousOwner?.activeSurfaceContainer?.let { host.removeVideoContainer(it) }
                    activeBackend = FiraVideoSurfaceBackend.NONE
                }
            } finally {
                isTransitioningBackend = false
            }
        }

        if (!baselineCaptured) {
            baselineCaptured = host.captureBaselineWindowColorMode()
        }

        activeBackend = backend
        activeColorMode = initialColorMode
        host.applyWindowColorMode(initialColorMode)
        return true
    }

    /**
     * Attaches [container] and [surfaceView] beneath Flutter's transparent
     * overlay if and only if [backend] holds exclusive ownership.
     */
    fun attachSurfaceContainer(
        backend: FiraVideoSurfaceBackend,
        container: ViewGroup,
        surfaceView: SurfaceView,
    ): Boolean {
        if (activeBackend != backend) return false
        return host.attachVideoContainer(container, surfaceView)
    }

    /**
     * Updates Activity window color mode (`DEFAULT`, `WIDE_COLOR_GAMUT`, `HDR`)
     * if and only if [backend] currently owns the active video surface.
     */
    fun setWindowColorMode(
        backend: FiraVideoSurfaceBackend,
        mode: FiraWindowColorMode,
    ): Boolean {
        if (activeBackend != backend) return false
        if (!baselineCaptured) {
            baselineCaptured = host.captureBaselineWindowColorMode()
        }
        activeColorMode = mode
        return host.applyWindowColorMode(mode)
    }

    /**
     * Handles `SurfaceHolder.Callback.surfaceCreated` for [backend], ignoring
     * stale callbacks from non-owning backends.
     */
    fun onSurfaceCreated(
        backend: FiraVideoSurfaceBackend,
        surfaceView: SurfaceView,
        container: ViewGroup?,
    ): Boolean {
        if (activeBackend != backend) return false
        host.applyWindowColorMode(activeColorMode)
        host.reassertVideoSurfaceOverlay(surfaceView, container)
        onVideoSurfaceRecreated?.invoke()
        return true
    }

    /**
     * Handles `SurfaceHolder.Callback.surfaceChanged` for [backend], keeping
     * Flutter's transparent OSD overlay composited on top.
     */
    fun onSurfaceChanged(
        backend: FiraVideoSurfaceBackend,
        surfaceView: SurfaceView?,
        container: ViewGroup?,
    ): Boolean {
        if (activeBackend != backend) return false
        host.reassertVideoSurfaceOverlay(surfaceView, container)
        return true
    }

    /**
     * Records surface destruction for [backend] and notifies lifecycle listeners.
     */
    fun onSurfaceDestroyed(backend: FiraVideoSurfaceBackend) {
        if (activeBackend == backend) {
            onVideoSurfaceDestroyed?.invoke(backend)
        }
    }

    /**
     * Releases video surface ownership for [backend] and removes [containerToRemove].
     *
     * Restores Flutter's default Z-order and the Activity's baseline window
     * color mode only when no other native backend is taking over.
     */
    fun releaseBackend(
        backend: FiraVideoSurfaceBackend,
        containerToRemove: ViewGroup? = null,
    ) {
        if (containerToRemove != null) {
            host.removeVideoContainer(containerToRemove)
        }
        if (activeBackend != backend) return

        activeBackend = FiraVideoSurfaceBackend.NONE
        activeColorMode = FiraWindowColorMode.DEFAULT

        if (!isTransitioningBackend) {
            host.restoreFlutterZOrder()
            host.restoreBaselineWindowColorMode()
            baselineCaptured = false
        }
    }

    fun onActivityResume() {
        val current = activeBackend
        if (current == FiraVideoSurfaceBackend.NONE) return
        val owner = owners[current]
        host.applyWindowColorMode(activeColorMode)
        if (owner != null) {
            host.reassertVideoSurfaceOverlay(owner.activeVideoSurfaceView, owner.activeSurfaceContainer)
            owner.onCoordinatorResume()
        }
    }

    fun onActivityPause(isInPip: Boolean) {
        isInPipMode = isInPip
        val current = activeBackend
        if (current == FiraVideoSurfaceBackend.NONE) return
        owners[current]?.onCoordinatorPause(isInPip)
    }

    fun onPictureInPictureModeChanged(isInPip: Boolean, newConfig: Configuration?) {
        val wasInPip = isInPipMode
        isInPipMode = isInPip
        val current = activeBackend
        if (current == FiraVideoSurfaceBackend.NONE) return
        val owner = owners[current]
        host.applyWindowColorMode(activeColorMode)
        if (owner != null) {
            host.reassertVideoSurfaceOverlay(owner.activeVideoSurfaceView, owner.activeSurfaceContainer)
            owner.onCoordinatorPipModeChanged(isInPip, newConfig)
        }
        if (wasInPip && !isInPip) {
            onVideoSurfaceRecreated?.invoke()
        }
    }

    fun onConfigurationChanged(newConfig: Configuration) {
        val current = activeBackend
        if (current == FiraVideoSurfaceBackend.NONE) return
        val owner = owners[current]
        host.applyWindowColorMode(activeColorMode)
        if (owner != null) {
            host.reassertVideoSurfaceOverlay(owner.activeVideoSurfaceView, owner.activeSurfaceContainer)
            owner.onCoordinatorConfigurationChanged(newConfig)
        }
    }

    fun onTrimMemory(level: Int) {
        for (owner in owners.values.toList()) {
            owner.onCoordinatorTrimMemory(level)
        }
    }

    fun notifyVideoSurfaceRecreated(backend: FiraVideoSurfaceBackend) {
        if (activeBackend == backend) {
            onVideoSurfaceRecreated?.invoke()
        }
    }

    fun disposeAll() {
        val current = activeBackend
        if (current != FiraVideoSurfaceBackend.NONE) {
            val owner = owners[current]
            owner?.onSurfaceOwnershipRevoked()
            if (activeBackend == current) {
                releaseBackend(current, owner?.activeSurfaceContainer)
            }
        }
        owners.clear()
        isInPipMode = false
    }
}
