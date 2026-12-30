// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

/**
 * Explicit backend lifecycle states for Android Media3 / ExoPlayer, tracked per
 * monotonic `openGeneration`.
 *
 * Calling `open` only transitions to [OPENING]; Dart must wait for [PREPARED] /
 * [FIRST_FRAME] / [PLAYING] before treating the native playback pipeline as
 * ready, and handle [FAILED] (scoped to `generation`) for fallback.
 */
enum class Media3BackendLifecycleState(val wireValue: String) {
    CREATED("created"),
    OPENING("opening"),
    PREPARED("prepared"),
    FIRST_FRAME("first_frame"),
    PLAYING("playing"),
    FAILED("failed"),
    DISPOSING("disposing"),
}

/**
 * Deterministic lifecycle state machine and event emitter for
 * [FiraMedia3Controller].
 *
 * Kept free of Android framework calls so it can be verified directly in pure
 * JVM unit tests.
 */
internal class FiraMedia3LifecycleTracker(
    private val clockMs: () -> Long = { System.currentTimeMillis() },
    private val onEmitEvent: (Map<String, Any?>) -> Unit,
) {
    var state: Media3BackendLifecycleState = Media3BackendLifecycleState.CREATED
        private set

    var generation: Int = 0
        private set

    var hasRenderedFirstFrame: Boolean = false
        private set

    var hasVideoTrack: Boolean = true
        private set

    var videoWidth: Int? = null
        private set

    var videoHeight: Int? = null
        private set

    var lastErrorCode: String? = null
        private set

    var lastErrorMessage: String? = null
        private set

    private var hasEmittedCreatedForCurrentInstance: Boolean = false

    fun onInitialized() {
        hasRenderedFirstFrame = false
        hasVideoTrack = true
        videoWidth = null
        videoHeight = null
        lastErrorCode = null
        lastErrorMessage = null
        if (!hasEmittedCreatedForCurrentInstance || state == Media3BackendLifecycleState.DISPOSING) {
            val prev = if (hasEmittedCreatedForCurrentInstance) state else null
            state = Media3BackendLifecycleState.CREATED
            hasEmittedCreatedForCurrentInstance = true
            emitLifecycleEvent(previousState = prev)
        }
    }

    /**
     * Begins a new media open generation and transitions immediately to
     * [Media3BackendLifecycleState.OPENING].
     */
    fun beginOpen(): Int {
        generation += 1
        hasRenderedFirstFrame = false
        hasVideoTrack = true
        videoWidth = null
        videoHeight = null
        lastErrorCode = null
        lastErrorMessage = null
        transitionTo(Media3BackendLifecycleState.OPENING, forceEmit = true)
        return generation
    }

    /**
     * Builds the MethodChannel `open` acknowledgement confirming that open was
     * accepted into [Media3BackendLifecycleState.OPENING] (NOT yet ready or
     * first-frame rendered).
     */
    fun buildOpenAcceptedResponse(openGeneration: Int): Map<String, Any?> = mapOf(
        "accepted" to true,
        "ok" to true,
        "state" to Media3BackendLifecycleState.OPENING.wireValue,
        "generation" to openGeneration,
    )

    /**
     * Marks [openGeneration] as [Media3BackendLifecycleState.FAILED] and builds
     * a structured MethodChannel `open` rejection payload.
     */
    fun buildOpenRejectedResponse(
        openGeneration: Int,
        errorCode: String,
        errorMessage: String,
    ): Map<String, Any?> {
        onError(errorCode = errorCode, errorMessage = errorMessage, eventGeneration = openGeneration)
        return mapOf(
            "accepted" to false,
            "ok" to false,
            "state" to Media3BackendLifecycleState.FAILED.wireValue,
            "generation" to openGeneration,
            "errorCode" to errorCode,
            "errorMessage" to errorMessage,
        )
    }

    fun onTracksUpdated(hasVideoTrack: Boolean) {
        this.hasVideoTrack = hasVideoTrack
    }

    fun onPlayerStateReady(isPlaying: Boolean) {
        if (generation <= 0 ||
            state == Media3BackendLifecycleState.DISPOSING ||
            state == Media3BackendLifecycleState.FAILED
        ) {
            return
        }
        if (state == Media3BackendLifecycleState.OPENING ||
            state == Media3BackendLifecycleState.CREATED
        ) {
            transitionTo(Media3BackendLifecycleState.PREPARED)
        }
        if (hasRenderedFirstFrame && state == Media3BackendLifecycleState.PREPARED) {
            transitionTo(Media3BackendLifecycleState.FIRST_FRAME)
        }
        if (isPlaying && canAdvanceToPlaying()) {
            transitionTo(Media3BackendLifecycleState.PLAYING)
        }
    }

    fun onRenderedFirstFrame(
        width: Int? = null,
        height: Int? = null,
        isPlaying: Boolean = false,
    ) {
        if (generation <= 0 ||
            state == Media3BackendLifecycleState.DISPOSING ||
            state == Media3BackendLifecycleState.FAILED
        ) {
            return
        }
        if (width != null && width > 0) videoWidth = width
        if (height != null && height > 0) videoHeight = height
        hasRenderedFirstFrame = true

        if (state == Media3BackendLifecycleState.OPENING ||
            state == Media3BackendLifecycleState.CREATED
        ) {
            transitionTo(Media3BackendLifecycleState.PREPARED)
        }
        if (state == Media3BackendLifecycleState.PREPARED) {
            transitionTo(Media3BackendLifecycleState.FIRST_FRAME)
        }
        if (isPlaying && state == Media3BackendLifecycleState.FIRST_FRAME) {
            transitionTo(Media3BackendLifecycleState.PLAYING)
        }
    }

    fun onVideoSizeChanged(
        width: Int,
        height: Int,
        isPlaying: Boolean = false,
    ) {
        if (width <= 0 || height <= 0) return
        if (generation <= 0 ||
            state == Media3BackendLifecycleState.DISPOSING ||
            state == Media3BackendLifecycleState.FAILED
        ) {
            return
        }
        videoWidth = width
        videoHeight = height
        hasVideoTrack = true
        if (hasRenderedFirstFrame) {
            if (state == Media3BackendLifecycleState.OPENING ||
                state == Media3BackendLifecycleState.CREATED
            ) {
                transitionTo(Media3BackendLifecycleState.PREPARED)
            }
            if (state == Media3BackendLifecycleState.PREPARED) {
                transitionTo(Media3BackendLifecycleState.FIRST_FRAME)
            }
            if (isPlaying && state == Media3BackendLifecycleState.FIRST_FRAME) {
                transitionTo(Media3BackendLifecycleState.PLAYING)
            }
        }
    }

    fun onIsPlayingChanged(isPlaying: Boolean, isReady: Boolean) {
        if (!isPlaying) return
        if (generation <= 0 ||
            state == Media3BackendLifecycleState.DISPOSING ||
            state == Media3BackendLifecycleState.FAILED
        ) {
            return
        }
        if (isReady &&
            (state == Media3BackendLifecycleState.OPENING || state == Media3BackendLifecycleState.CREATED)
        ) {
            transitionTo(Media3BackendLifecycleState.PREPARED)
        }
        if (canAdvanceToPlaying()) {
            transitionTo(Media3BackendLifecycleState.PLAYING)
        }
    }

    fun onError(
        errorCode: String,
        errorMessage: String,
        eventGeneration: Int = generation,
    ) {
        if (state == Media3BackendLifecycleState.DISPOSING) return
        if (eventGeneration != generation) return
        lastErrorCode = errorCode
        lastErrorMessage = errorMessage
        transitionTo(Media3BackendLifecycleState.FAILED, forceEmit = true)
    }

    fun onDisposing() {
        if (state == Media3BackendLifecycleState.DISPOSING) return
        transitionTo(Media3BackendLifecycleState.DISPOSING)
    }

    fun currentSnapshotEvent(): Map<String, Any?> = buildEventPayload(previousState = null)

    private fun canAdvanceToPlaying(): Boolean {
        if (state == Media3BackendLifecycleState.FIRST_FRAME) return true
        return state == Media3BackendLifecycleState.PREPARED && (!hasVideoTrack || hasRenderedFirstFrame)
    }

    private fun transitionTo(
        next: Media3BackendLifecycleState,
        forceEmit: Boolean = false,
    ) {
        if (!forceEmit && state == next) return
        val prev = state
        state = next
        emitLifecycleEvent(previousState = prev)
    }

    private fun emitLifecycleEvent(previousState: Media3BackendLifecycleState?) {
        onEmitEvent(buildEventPayload(previousState = previousState))
    }

    private fun buildEventPayload(previousState: Media3BackendLifecycleState?): Map<String, Any?> =
        mapOf(
            "type" to "lifecycleState",
            "state" to state.wireValue,
            "previousState" to previousState?.wireValue,
            "generation" to generation,
            "videoWidth" to videoWidth,
            "videoHeight" to videoHeight,
            "errorCode" to lastErrorCode,
            "errorMessage" to lastErrorMessage,
            "timestampMs" to clockMs(),
        )
}
