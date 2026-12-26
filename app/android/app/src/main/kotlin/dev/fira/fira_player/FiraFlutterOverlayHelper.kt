package dev.fira.fira_player

import android.graphics.PixelFormat
import android.os.Build
import android.view.SurfaceView
import android.view.TextureView
import android.view.View
import android.view.ViewGroup

/**
 * Manages Android SurfaceView Z-order composition so Fira's native Media3
 * 10-bit HDR / Dolby Vision SurfaceView sits directly beneath Flutter's
 * transparent UI layer (OSD, Cinema Drawer, Danmaku, Gestures) across
 * Android 7–17 (including API 36+ `SurfaceView.compositionOrder`).
 */
internal object FiraFlutterOverlayHelper {
    fun findFlutterContainer(contentView: ViewGroup, excludeView: View? = null): ViewGroup? {
        for (i in contentView.childCount - 1 downTo 0) {
            val child = contentView.getChildAt(i)
            if (child === excludeView || child !is ViewGroup) continue
            if (findRenderSurface(child) != null) return child
        }
        return null
    }

    private fun findRenderSurface(root: ViewGroup): View? {
        for (i in 0 until root.childCount) {
            val child = root.getChildAt(i)
            if (child is SurfaceView || child is TextureView) return child
            if (child is ViewGroup) {
                findRenderSurface(child)?.let { return it }
            }
        }
        return null
    }

    fun applyVideoSurfaceZOrder(surfaceView: SurfaceView) {
        surfaceView.setZOrderOnTop(false)
        surfaceView.setZOrderMediaOverlay(false)
        if (Build.VERSION.SDK_INT >= 36) {
            applyCompositionOrderReflective(surfaceView, -2)
        }
    }

    fun ensureFlutterOverlayOnTop(contentView: ViewGroup, videoContainer: ViewGroup?) {
        val flutterContainer = findFlutterContainer(contentView, videoContainer) ?: return
        if (contentView.getChildAt(contentView.childCount - 1) !== flutterContainer) {
            contentView.bringChildToFront(flutterContainer)
        }
        when (val surface = findRenderSurface(flutterContainer)) {
            is SurfaceView -> {
                if (Build.VERSION.SDK_INT >= 36) {
                    surface.setZOrderOnTop(false)
                    surface.setZOrderMediaOverlay(false)
                    applyCompositionOrderReflective(surface, 1)
                } else {
                    surface.setZOrderOnTop(true)
                }
                surface.holder.setFormat(PixelFormat.TRANSLUCENT)
            }
            is TextureView -> surface.isOpaque = false
        }
    }

    fun restoreFlutterZOrder(contentView: ViewGroup) {
        val flutterContainer = findFlutterContainer(contentView, null) ?: return
        when (val surface = findRenderSurface(flutterContainer)) {
            is SurfaceView -> {
                if (Build.VERSION.SDK_INT >= 36) {
                    applyCompositionOrderReflective(surface, 0)
                } else {
                    surface.setZOrderOnTop(false)
                }
            }
            else -> Unit
        }
    }

    private fun applyCompositionOrderReflective(view: SurfaceView, order: Int) {
        // Uses reflection so builds with compileSdk 35 OR 36+ both compile cleanly
        // while honoring Android 16/17 SurfaceView.setCompositionOrder(int) at runtime.
        try {
            val method = SurfaceView::class.java.getMethod("setCompositionOrder", Int::class.javaPrimitiveType)
            method.invoke(view, order)
        } catch (_: Throwable) {
            view.setZOrderOnTop(order > 0)
        }
    }
}
