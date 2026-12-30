// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.content.res.Configuration
import android.view.SurfaceView
import android.view.ViewGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FiraVideoSurfaceCoordinatorTest {

    private class FakeSurfaceHost : FiraVideoSurfaceHost {
        var baselineCaptureCount = 0
        var baselineRestoreCount = 0
        var restoreFlutterZOrderCount = 0
        var reassertCount = 0
        val appliedColorModes = ArrayList<FiraWindowColorMode>()

        override fun captureBaselineWindowColorMode(): Boolean {
            baselineCaptureCount++
            return true
        }

        override fun applyWindowColorMode(mode: FiraWindowColorMode): Boolean {
            appliedColorModes.add(mode)
            return true
        }

        override fun restoreBaselineWindowColorMode() {
            baselineRestoreCount++
        }

        override fun attachVideoContainer(container: ViewGroup, surfaceView: SurfaceView): Boolean = true

        override fun removeVideoContainer(container: ViewGroup) {}

        override fun reassertVideoSurfaceOverlay(surfaceView: SurfaceView?, container: ViewGroup?) {
            reassertCount++
        }

        override fun restoreFlutterZOrder() {
            restoreFlutterZOrderCount++
        }
    }

    private class FakeSurfaceOwner(
        override val surfaceBackend: FiraVideoSurfaceBackend,
        private val coordinator: FiraVideoSurfaceCoordinator,
    ) : FiraVideoSurfaceOwner {
        override val activeVideoSurfaceView: SurfaceView? = null
        override val activeSurfaceContainer: ViewGroup? = null

        var revokedCount = 0
        var resumeCount = 0
        var pauseCount = 0
        var lastPauseInPip: Boolean? = null
        var pipChangedCalls = ArrayList<Boolean>()
        var trimMemoryLevels = ArrayList<Int>()

        override fun onSurfaceOwnershipRevoked() {
            revokedCount++
            coordinator.releaseBackend(surfaceBackend, null)
        }

        override fun onCoordinatorResume() {
            resumeCount++
        }

        override fun onCoordinatorPause(isInPip: Boolean) {
            pauseCount++
            lastPauseInPip = isInPip
        }

        override fun onCoordinatorPipModeChanged(isInPip: Boolean, newConfig: Configuration?) {
            pipChangedCalls.add(isInPip)
        }

        override fun onCoordinatorTrimMemory(level: Int) {
            trimMemoryLevels.add(level)
        }
    }

    @Test
    fun exclusiveOwnershipRevokesPreviousBackendWithoutIntermediateRestoreFlicker() {
        val host = FakeSurfaceHost()
        var surfaceRecreatedCount = 0
        val coordinator = FiraVideoSurfaceCoordinator(
            host = host,
            onVideoSurfaceRecreated = { surfaceRecreatedCount++ },
        )
        val media3Owner = FakeSurfaceOwner(FiraVideoSurfaceBackend.MEDIA3, coordinator)
        val mpvOwner = FakeSurfaceOwner(FiraVideoSurfaceBackend.MPV_HDR, coordinator)
        coordinator.registerOwner(media3Owner)
        coordinator.registerOwner(mpvOwner)

        assertTrue(coordinator.acquireBackend(FiraVideoSurfaceBackend.MEDIA3, FiraWindowColorMode.DEFAULT))
        assertEquals(FiraVideoSurfaceBackend.MEDIA3, coordinator.activeBackend)
        assertEquals(1, host.baselineCaptureCount)

        // Media3 engages HDR mode, then wide color gamut.
        assertTrue(coordinator.setWindowColorMode(FiraVideoSurfaceBackend.MEDIA3, FiraWindowColorMode.HDR))
        assertEquals(FiraWindowColorMode.HDR, coordinator.activeColorMode)
        assertTrue(
            coordinator.setWindowColorMode(
                FiraVideoSurfaceBackend.MEDIA3,
                FiraWindowColorMode.WIDE_COLOR_GAMUT,
            ),
        )
        assertEquals(FiraWindowColorMode.WIDE_COLOR_GAMUT, coordinator.activeColorMode)

        // Non-owning MPV_HDR must be rejected from clobbering Media3's color mode.
        assertFalse(coordinator.setWindowColorMode(FiraVideoSurfaceBackend.MPV_HDR, FiraWindowColorMode.DEFAULT))
        assertEquals(FiraWindowColorMode.WIDE_COLOR_GAMUT, coordinator.activeColorMode)

        // Switching directly to MPV_HDR revokes Media3 synchronously WITHOUT flickering Z-order/baseline.
        assertTrue(coordinator.acquireBackend(FiraVideoSurfaceBackend.MPV_HDR, FiraWindowColorMode.HDR))
        assertEquals(1, media3Owner.revokedCount)
        assertEquals(FiraVideoSurfaceBackend.MPV_HDR, coordinator.activeBackend)
        assertEquals(FiraWindowColorMode.HDR, coordinator.activeColorMode)
        assertEquals(0, host.restoreFlutterZOrderCount)
        assertEquals(0, host.baselineRestoreCount)

        // Stale Media3 color mode update is rejected after revocation.
        assertFalse(coordinator.setWindowColorMode(FiraVideoSurfaceBackend.MEDIA3, FiraWindowColorMode.DEFAULT))
        assertEquals(FiraWindowColorMode.HDR, coordinator.activeColorMode)

        // Releasing active MPV_HDR returns to NONE and restores Flutter Z-order + baseline color mode.
        coordinator.releaseBackend(FiraVideoSurfaceBackend.MPV_HDR, null)
        assertEquals(FiraVideoSurfaceBackend.NONE, coordinator.activeBackend)
        assertEquals(FiraWindowColorMode.DEFAULT, coordinator.activeColorMode)
        assertEquals(1, host.restoreFlutterZOrderCount)
        assertEquals(1, host.baselineRestoreCount)
        assertEquals(0, surfaceRecreatedCount)
    }

    @Test
    fun pipResumePauseAndTrimMemoryRouteOnlyToActiveBackend() {
        val host = FakeSurfaceHost()
        var surfaceRecreatedCount = 0
        val coordinator = FiraVideoSurfaceCoordinator(
            host = host,
            onVideoSurfaceRecreated = { surfaceRecreatedCount++ },
        )
        val media3Owner = FakeSurfaceOwner(FiraVideoSurfaceBackend.MEDIA3, coordinator)
        val mpvOwner = FakeSurfaceOwner(FiraVideoSurfaceBackend.MPV_HDR, coordinator)
        coordinator.registerOwner(media3Owner)
        coordinator.registerOwner(mpvOwner)

        coordinator.acquireBackend(FiraVideoSurfaceBackend.MEDIA3, FiraWindowColorMode.HDR)

        coordinator.onActivityPause(isInPip = true)
        assertEquals(1, media3Owner.pauseCount)
        assertEquals(true, media3Owner.lastPauseInPip)
        assertEquals(0, mpvOwner.pauseCount)

        coordinator.onPictureInPictureModeChanged(isInPip = true, newConfig = null)
        assertTrue(coordinator.isInPipMode)
        assertEquals(listOf(true), media3Owner.pipChangedCalls)
        assertEquals(0, surfaceRecreatedCount)

        // Exiting PiP triggers surfaceRecreated callback so AFR re-applies cleanly.
        coordinator.onPictureInPictureModeChanged(isInPip = false, newConfig = null)
        assertFalse(coordinator.isInPipMode)
        assertEquals(listOf(true, false), media3Owner.pipChangedCalls)
        assertEquals(1, surfaceRecreatedCount)

        coordinator.onActivityResume()
        assertEquals(1, media3Owner.resumeCount)
        assertEquals(0, mpvOwner.resumeCount)

        coordinator.onTrimMemory(20)
        assertEquals(listOf(20), media3Owner.trimMemoryLevels)
        assertEquals(listOf(20), mpvOwner.trimMemoryLevels)

        coordinator.disposeAll()
        assertEquals(FiraVideoSurfaceBackend.NONE, coordinator.activeBackend)
        assertEquals(1, media3Owner.revokedCount)
    }
}
