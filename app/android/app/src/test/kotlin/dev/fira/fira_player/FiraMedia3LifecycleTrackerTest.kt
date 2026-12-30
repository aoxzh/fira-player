// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FiraMedia3LifecycleTrackerTest {

    @Test
    fun fullVideoLifecycleProgressesMonotonicallyWithGeneration() {
        var now = 1_000L
        val events = ArrayList<Map<String, Any?>>()
        val tracker = FiraMedia3LifecycleTracker(
            clockMs = { now.also { now += 10L } },
            onEmitEvent = { events.add(it) },
        )

        tracker.onInitialized()
        assertEquals(Media3BackendLifecycleState.CREATED, tracker.state)
        assertEquals(0, tracker.generation)

        val gen1 = tracker.beginOpen()
        assertEquals(1, gen1)
        assertEquals(Media3BackendLifecycleState.OPENING, tracker.state)

        val openAck = tracker.buildOpenAcceptedResponse(gen1)
        assertEquals(true, openAck["accepted"])
        assertEquals(true, openAck["ok"])
        assertEquals("opening", openAck["state"])
        assertEquals(1, openAck["generation"])

        // Playing before first frame on a video stream must hold at prepared until first_frame arrives.
        tracker.onPlayerStateReady(isPlaying = true)
        assertEquals(Media3BackendLifecycleState.PREPARED, tracker.state)

        tracker.onRenderedFirstFrame(width = 3840, height = 2160, isPlaying = true)
        assertEquals(Media3BackendLifecycleState.PLAYING, tracker.state)
        assertEquals(3840, tracker.videoWidth)
        assertEquals(2160, tracker.videoHeight)

        tracker.onDisposing()
        assertEquals(Media3BackendLifecycleState.DISPOSING, tracker.state)

        // Post-dispose events must be ignored.
        tracker.onError("ERR_LATE", "stale late error", eventGeneration = gen1)
        assertEquals(Media3BackendLifecycleState.DISPOSING, tracker.state)

        val states = events.map { it["state"] }
        assertEquals(
            listOf("created", "opening", "prepared", "first_frame", "playing", "disposing"),
            states,
        )
        assertEquals("lifecycleState", events[1]["type"])
        assertEquals(1, events[3]["generation"])
        assertEquals(3840, events[3]["videoWidth"])
        assertEquals(2160, events[3]["videoHeight"])
    }

    @Test
    fun audioOnlyStreamAdvancesFromPreparedToPlayingWithoutFirstFrame() {
        val events = ArrayList<Map<String, Any?>>()
        val tracker = FiraMedia3LifecycleTracker(onEmitEvent = { events.add(it) })
        tracker.onInitialized()
        tracker.beginOpen()
        tracker.onTracksUpdated(hasVideoTrack = false)
        tracker.onPlayerStateReady(isPlaying = true)

        assertEquals(Media3BackendLifecycleState.PLAYING, tracker.state)
        assertEquals(
            listOf("created", "opening", "prepared", "playing"),
            events.map { it["state"] },
        )
    }

    @Test
    fun firstFrameBeforeStateReadyStillEmitsPreparedThenFirstFrame() {
        val events = ArrayList<Map<String, Any?>>()
        val tracker = FiraMedia3LifecycleTracker(onEmitEvent = { events.add(it) })
        tracker.onInitialized()
        tracker.beginOpen()
        tracker.onRenderedFirstFrame(width = 1920, height = 1080, isPlaying = false)

        assertEquals(Media3BackendLifecycleState.FIRST_FRAME, tracker.state)
        assertEquals(
            listOf("created", "opening", "prepared", "first_frame"),
            events.map { it["state"] },
        )

        tracker.onIsPlayingChanged(isPlaying = true, isReady = true)
        assertEquals(Media3BackendLifecycleState.PLAYING, tracker.state)
        assertEquals("playing", events.last()["state"])
    }

    @Test
    fun staleGenerationErrorsAreDroppedAndCurrentErrorsTransitionToFailed() {
        val events = ArrayList<Map<String, Any?>>()
        val tracker = FiraMedia3LifecycleTracker(onEmitEvent = { events.add(it) })
        tracker.onInitialized()
        val gen1 = tracker.beginOpen()
        val gen2 = tracker.beginOpen()
        assertEquals(2, gen2)

        // Error tagged with gen1 must not corrupt gen2.
        tracker.onError("ERROR_CODE_IO_BAD_HTTP_STATUS", "old stream error", eventGeneration = gen1)
        assertEquals(Media3BackendLifecycleState.OPENING, tracker.state)
        assertNull(tracker.lastErrorCode)

        // Error tagged with gen2 transitions cleanly to failed.
        tracker.onError("ERROR_CODE_DECODER_INIT_FAILED", "DV decoder failed", eventGeneration = gen2)
        assertEquals(Media3BackendLifecycleState.FAILED, tracker.state)
        assertEquals("ERROR_CODE_DECODER_INIT_FAILED", tracker.lastErrorCode)
        assertEquals("DV decoder failed", tracker.lastErrorMessage)
        assertEquals("failed", events.last()["state"])
        assertEquals(2, events.last()["generation"])
    }

    @Test
    fun openRejectionMarksFailedAndReturnsStructuredErrorMap() {
        val events = ArrayList<Map<String, Any?>>()
        val tracker = FiraMedia3LifecycleTracker(onEmitEvent = { events.add(it) })
        val gen = tracker.beginOpen()

        val rejected = tracker.buildOpenRejectedResponse(
            openGeneration = gen,
            errorCode = "INVALID_URI",
            errorMessage = "Media URI is empty",
        )
        assertFalse(rejected["accepted"] as Boolean)
        assertFalse(rejected["ok"] as Boolean)
        assertEquals("failed", rejected["state"])
        assertEquals(gen, rejected["generation"])
        assertEquals("INVALID_URI", rejected["errorCode"])
        assertEquals("Media URI is empty", rejected["errorMessage"])
        assertEquals(Media3BackendLifecycleState.FAILED, tracker.state)
        assertTrue(events.any { it["state"] == "failed" && it["errorCode"] == "INVALID_URI" })
    }
}
