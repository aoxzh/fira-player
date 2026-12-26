package dev.fira.fira_player

import android.app.Activity
import android.os.Build
import android.view.Display
import android.view.Surface
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Android Auto Frame-Rate Matching (AFR) controller supporting 23.976 / 24 / 25 /
 * 29.97 / 30 / 50 / 59.94 / 60 fps cinema & broadcast playback across API 23–36+.
 *
 * Strategy:
 * - Inspects [Display.getSupportedModes] matching the active display's physical
 *   resolution so resolution is never downgraded.
 * - Matches exact rates (1×) or clean integer multiples (2×/3×/4×/5×/6×, e.g.
 *   23.976fps -> 23.976Hz / 47.95Hz / 72Hz / 119.88Hz / 120Hz) while rejecting
 *   3:2 pulldown judder modes (like 60Hz for 23.976fps).
 * - On Android 12+ (API 31+), respects seamless-only preference using
 *   [Display.Mode.getAlternativeRefreshRates] and targets ONLY the dedicated
 *   video [SurfaceView] (never Flutter overlay views) with [Surface.setFrameRate].
 * - Supports re-applying active AFR cleanly on `Activity.onResume` and surface
 *   recreation, and restores the default / highest UI refresh rate when playback ends.
 */
class FiraFrameRateController(
    private val activity: Activity,
    private val videoSurfaceProvider: (() -> SurfaceView?)? = null,
) {

    companion object {
        private const val MIN_VALID_FPS = 10.0
        private const val MAX_VALID_FPS = 240.0
        private const val MAX_MULTIPLE = 8
        private const val MATCH_REL_TOLERANCE = 0.005 // 0.5%: allows 23.976 -> 24/48/120Hz, rejects 24 -> 60Hz
        private const val PRECISE_REL_TOLERANCE = 0.0005 // 0.05%: distinguishes 23.976Hz from 24.000Hz
        private const val SEAMLESS_HZ_EPSILON = 0.08
    }

    private var defaultModeId: Int? = null
    private var defaultModeHz: Double? = null
    private var afrActive: Boolean = false
    private var lastAppliedFps: Double? = null
    private var lastAllowNonSeamless: Boolean = false

    /**
     * Selects the highest supported refresh-rate [Display.Mode] matching the
     * current physical display dimensions (90Hz / 120Hz / 144Hz) for smooth UI
     * navigation and captures it as the default restoration mode.
     */
    fun enableHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val currentDisplay = resolveDisplay() ?: return
            val activeMode = currentDisplay.mode ?: return
            val sameResModes = currentDisplay.supportedModes.filter {
                it.physicalWidth == activeMode.physicalWidth &&
                    it.physicalHeight == activeMode.physicalHeight
            }
            val bestMode = sameResModes.maxByOrNull { it.refreshRate } ?: activeMode
            defaultModeId = bestMode.modeId
            defaultModeHz = bestMode.refreshRate.toDouble()
            if (bestMode.modeId != activeMode.modeId && bestMode.refreshRate > activeMode.refreshRate) {
                val attrs = activity.window.attributes
                attrs.preferredDisplayModeId = bestMode.modeId
                activity.window.attributes = attrs
            }
        } catch (_: Throwable) {
            // Never fail Activity launch if OEM display mode API misbehaves.
        }
    }

    /**
     * Re-applies active AFR display mode and video surface frame rate after
     * returning from background, screen lock/unlock, or PiP expansion.
     */
    fun onActivityResume() {
        val fps = lastAppliedFps
        if (afrActive && fps != null) {
            matchFrameRate(fps, lastAllowNonSeamless)
        }
    }

    /**
     * Re-applies `Surface.setFrameRate` to the newly recreated video [SurfaceView]
     * when AFR is currently active.
     */
    fun reapplyVideoSurfaceFrameRate() {
        val fps = lastAppliedFps
        if (afrActive && fps != null) {
            applySurfaceFrameRate(fps.toFloat(), lastAllowNonSeamless)
        }
    }

    /**
     * Matches the display refresh rate to [fps].
     *
     * Returns a map containing:
     * - `matched`: Boolean
     * - `appliedHz`: Double
     * - `modeId`: Int
     * - `strategy`: String
     */
    fun matchFrameRate(fps: Double, allowNonSeamless: Boolean): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return mapOf(
                "matched" to false,
                "appliedHz" to 0.0,
                "modeId" to 0,
                "strategy" to "unsupported_sdk",
            )
        }
        if (!fps.isFinite() || fps < MIN_VALID_FPS || fps > MAX_VALID_FPS) {
            return mapOf(
                "matched" to false,
                "appliedHz" to 0.0,
                "modeId" to 0,
                "strategy" to "invalid_fps",
            )
        }

        val currentDisplay = resolveDisplay() ?: return mapOf(
            "matched" to false,
            "appliedHz" to 0.0,
            "modeId" to 0,
            "strategy" to "no_display",
        )
        val activeMode = currentDisplay.mode ?: return mapOf(
            "matched" to false,
            "appliedHz" to 0.0,
            "modeId" to 0,
            "strategy" to "no_active_mode",
        )

        if (defaultModeId == null) {
            defaultModeId = activeMode.modeId
            defaultModeHz = activeMode.refreshRate.toDouble()
        }

        val sameResModes = currentDisplay.supportedModes.filter {
            it.physicalWidth == activeMode.physicalWidth &&
                it.physicalHeight == activeMode.physicalHeight
        }
        if (sameResModes.isEmpty()) {
            return mapOf(
                "matched" to false,
                "appliedHz" to activeMode.refreshRate.toDouble(),
                "modeId" to activeMode.modeId,
                "strategy" to "no_matching_mode",
            )
        }

        val seamlessRates = collectSeamlessRates(activeMode)
        val bestMode = pickBestDisplayMode(
            videoFps = fps,
            modes = sameResModes,
            seamlessRates = seamlessRates,
            allowNonSeamless = allowNonSeamless,
        )

        val surfaceApplied = applySurfaceFrameRate(fps.toFloat(), allowNonSeamless)

        if (bestMode == null) {
            return if (surfaceApplied && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                afrActive = true
                lastAppliedFps = fps
                lastAllowNonSeamless = allowNonSeamless
                mapOf(
                    "matched" to false,
                    "appliedHz" to activeMode.refreshRate.toDouble(),
                    "modeId" to activeMode.modeId,
                    "strategy" to "surface_hint_only",
                )
            } else {
                mapOf(
                    "matched" to false,
                    "appliedHz" to activeMode.refreshRate.toDouble(),
                    "modeId" to activeMode.modeId,
                    "strategy" to "no_matching_mode",
                )
            }
        }

        val modeApplied = applyDisplayMode(bestMode.modeId)
        val strategy = when {
            modeApplied && surfaceApplied -> "display_mode_and_surface"
            modeApplied -> "display_mode"
            surfaceApplied -> "surface_frame_rate"
            else -> "apply_failed"
        }
        val matched = modeApplied || surfaceApplied
        if (matched) {
            afrActive = true
            lastAppliedFps = fps
            lastAllowNonSeamless = allowNonSeamless
        }

        return mapOf(
            "matched" to matched,
            "appliedHz" to bestMode.refreshRate.toDouble(),
            "modeId" to bestMode.modeId,
            "strategy" to strategy,
        )
    }

    /**
     * Restores the original/high UI refresh rate and clears any video Surface frame rate hints.
     */
    fun restoreDefaultFrameRate(): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return mapOf(
                "restored" to false,
                "appliedHz" to 0.0,
                "modeId" to 0,
            )
        }
        afrActive = false
        lastAppliedFps = null
        lastAllowNonSeamless = false

        clearSurfaceFrameRate()

        val targetModeId = defaultModeId ?: 0
        val restored = if (targetModeId > 0) {
            applyDisplayMode(targetModeId)
        } else {
            enableHighRefreshRate()
            true
        }

        val currentHz = try {
            defaultModeHz ?: resolveDisplay()?.mode?.refreshRate?.toDouble() ?: 0.0
        } catch (_: Throwable) {
            0.0
        }

        return mapOf(
            "restored" to restored,
            "appliedHz" to currentHz,
            "modeId" to (defaultModeId ?: 0),
        )
    }

    /**
     * Reports current display refresh rate capabilities for Stats HUD and Settings UI.
     */
    fun getDisplayRefreshCapabilities(): Map<String, Any?> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return mapOf(
                "supported" to false,
                "seamlessSupported" to false,
                "currentHz" to 0.0,
                "currentModeId" to 0,
                "defaultModeId" to 0,
                "supportedHz" to emptyList<Double>(),
                "seamlessHz" to emptyList<Double>(),
                "physicalWidth" to 0,
                "physicalHeight" to 0,
                "afrActive" to false,
                "appliedFps" to null,
            )
        }
        return try {
            val currentDisplay = resolveDisplay()
            val activeMode = currentDisplay?.mode
            if (currentDisplay == null || activeMode == null) {
                return mapOf(
                    "supported" to false,
                    "seamlessSupported" to false,
                    "currentHz" to 0.0,
                    "currentModeId" to 0,
                    "defaultModeId" to 0,
                    "supportedHz" to emptyList<Double>(),
                    "seamlessHz" to emptyList<Double>(),
                    "physicalWidth" to 0,
                    "physicalHeight" to 0,
                    "afrActive" to false,
                    "appliedFps" to null,
                )
            }
            val sameResRates = currentDisplay.supportedModes
                .filter {
                    it.physicalWidth == activeMode.physicalWidth &&
                        it.physicalHeight == activeMode.physicalHeight
                }
                .map { it.refreshRate.toDouble() }
                .sorted()
                .distinct()
            val seamlessRates = collectSeamlessRates(activeMode).sorted()

            mapOf(
                "supported" to true,
                "seamlessSupported" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S),
                "currentHz" to activeMode.refreshRate.toDouble(),
                "currentModeId" to activeMode.modeId,
                "defaultModeId" to (defaultModeId ?: activeMode.modeId),
                "supportedHz" to sameResRates,
                "seamlessHz" to seamlessRates,
                "physicalWidth" to activeMode.physicalWidth,
                "physicalHeight" to activeMode.physicalHeight,
                "afrActive" to afrActive,
                "appliedFps" to lastAppliedFps,
            )
        } catch (_: Throwable) {
            mapOf(
                "supported" to false,
                "seamlessSupported" to false,
                "currentHz" to 0.0,
                "currentModeId" to 0,
                "defaultModeId" to 0,
                "supportedHz" to emptyList<Double>(),
                "seamlessHz" to emptyList<Double>(),
                "physicalWidth" to 0,
                "physicalHeight" to 0,
                "afrActive" to false,
                "appliedFps" to null,
            )
        }
    }

    private fun resolveDisplay(): Display? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                activity.display ?: @Suppress("DEPRECATION") activity.windowManager.defaultDisplay
            } else {
                @Suppress("DEPRECATION")
                activity.windowManager.defaultDisplay
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun collectSeamlessRates(activeMode: Display.Mode): List<Double> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return emptyList()
        return try {
            val out = mutableListOf(activeMode.refreshRate.toDouble())
            for (alt in activeMode.alternativeRefreshRates) {
                val d = alt.toDouble()
                if (d.isFinite() && d > 0.0 && out.none { abs(it - d) < 0.01 }) {
                    out.add(d)
                }
            }
            out
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private data class ScoredMode(
        val mode: Display.Mode,
        val isPrecise: Boolean,
        val multiple: Int,
        val relError: Double,
    )

    private fun pickBestDisplayMode(
        videoFps: Double,
        modes: List<Display.Mode>,
        seamlessRates: List<Double>,
        allowNonSeamless: Boolean,
    ): Display.Mode? {
        val restrictToSeamless = !allowNonSeamless &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            seamlessRates.isNotEmpty()

        val candidates = mutableListOf<ScoredMode>()
        for (mode in modes) {
            val hz = mode.refreshRate.toDouble()
            if (!hz.isFinite() || hz < videoFps * 0.99) continue
            if (restrictToSeamless && seamlessRates.none { abs(it - hz) <= SEAMLESS_HZ_EPSILON }) {
                continue
            }
            val multiple = (hz / videoFps).roundToInt()
            if (multiple < 1 || multiple > MAX_MULTIPLE) continue
            val expected = multiple * videoFps
            val relError = abs(hz - expected) / expected
            if (relError <= MATCH_REL_TOLERANCE) {
                candidates.add(
                    ScoredMode(
                        mode = mode,
                        isPrecise = relError <= PRECISE_REL_TOLERANCE,
                        multiple = multiple,
                        relError = relError,
                    ),
                )
            }
        }

        if (candidates.isEmpty()) return null
        return candidates.minWith(
            compareBy<ScoredMode>(
                { if (it.isPrecise) 0 else 1 },
                { it.multiple },
                { it.relError },
            ),
        ).mode
    }

    private fun applyDisplayMode(modeId: Int): Boolean {
        return try {
            val attrs = activity.window.attributes
            attrs.preferredDisplayModeId = modeId
            activity.window.attributes = attrs
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun applySurfaceFrameRate(frameRate: Float, allowNonSeamless: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        var applied = false
        try {
            val surfaces = findVideoSurfaces()
            for (surface in surfaces) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val strategy = if (allowNonSeamless) {
                        Surface.CHANGE_FRAME_RATE_ALWAYS
                    } else {
                        Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS
                    }
                    surface.setFrameRate(
                        frameRate,
                        Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE,
                        strategy,
                    )
                    applied = true
                } else {
                    surface.setFrameRate(
                        frameRate,
                        Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE,
                    )
                    applied = true
                }
            }
        } catch (_: Throwable) {
            // Surface.setFrameRate may throw on unsupported OEM surfaces; ignore gracefully.
        }
        return applied
    }

    private fun clearSurfaceFrameRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        try {
            val surfaces = findVideoSurfaces()
            for (surface in surfaces) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    surface.setFrameRate(
                        0f,
                        Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                        Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS,
                    )
                } else {
                    surface.setFrameRate(0f, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
                }
            }
        } catch (_: Throwable) {
            // Ignore surface teardown quirks.
        }
    }

    /**
     * Resolves ONLY the dedicated native video [SurfaceView](s), explicitly
     * excluding Flutter's UI/OSD overlay [SurfaceView] so AFR never throttles
     * Flutter's compositor or causes surface frame-rate contention.
     */
    private fun findVideoSurfaces(): List<Surface> {
        val explicit = videoSurfaceProvider?.invoke()
        if (explicit != null) {
            val surface = explicit.holder?.surface
            return if (surface != null && surface.isValid) listOf(surface) else emptyList()
        }

        val contentView = activity.findViewById<ViewGroup>(android.R.id.content) ?: return emptyList()
        val flutterContainer = FiraFlutterOverlayHelper.findFlutterContainer(contentView, null)
        val result = mutableListOf<Surface>()
        fun walk(view: View) {
            if (view === flutterContainer) return
            if (view.javaClass.name.contains("Flutter", ignoreCase = true)) return
            if (view is SurfaceView) {
                val surface = view.holder?.surface
                if (surface != null && surface.isValid) {
                    result.add(surface)
                }
            }
            if (view is ViewGroup) {
                for (i in 0 until view.childCount) {
                    walk(view.getChildAt(i))
                }
            }
        }
        walk(contentView)
        return result
    }
}
