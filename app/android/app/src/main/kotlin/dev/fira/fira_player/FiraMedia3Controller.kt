// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.app.Activity
import android.content.ComponentCallbacks2
import android.content.res.Configuration
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Metadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.SubtitleView
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToLong

/**
 * Native Android Media3 / ExoPlayer backend rendered onto a hardware SurfaceView
 * beneath Flutter's transparent UI layer.
 *
 * Delegates:
 * - Exclusive video surface ownership, Z-order, and Activity window color mode
 *   to [FiraVideoSurfaceCoordinator]
 * - Explicit open/readiness lifecycle tracking per generation to
 *   [FiraMedia3LifecycleTracker]
 * - Rich track listing, stable identity matching, and structured
 *   [Media3TrackSelectionResult] confirmation to [FiraMedia3TrackManager]
 * - MethodChannel argument parsing & routing to [FiraMedia3MethodRouter]
 * - AudioSink, passthrough, channel mixing, and AudioFX to [FiraMedia3AudioPipeline]
 * - Cache / DataSource / MediaSource construction to [FiraMedia3SourceBuilder]
 * - Subtitle styling, video geometry, screenshots, and telemetry formatting to
 *   [FiraMedia3VideoPresentation]
 * - AnalyticsListener telemetry & chapter probing to [FiraMedia3TelemetryCollector]
 */
@OptIn(UnstableApi::class)
class FiraMedia3Controller(
    private val activity: Activity,
    private val surfaceCoordinator: FiraVideoSurfaceCoordinator,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, FiraVideoSurfaceOwner {

    companion object {
        private const val TAG = "FiraMedia3Controller"
        const val METHOD_CHANNEL = "dev.fira.player/media3"
        const val EVENT_CHANNEL = "dev.fira.player/media3_events"
        private const val POSITION_POLL_MS = 250L
        private const val TELEMETRY_POLL_EVERY_TICKS = 4
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private var player: ExoPlayer? = null
    private var trackSelector: DefaultTrackSelector? = null
    private var surfaceContainer: FrameLayout? = null
    private var aspectContainer: AspectRatioFrameLayout? = null
    private var surfaceView: SurfaceView? = null
    private var subtitleView: SubtitleView? = null
    private var surfaceHolderCallback: SurfaceHolder.Callback? = null
    private var aspectLayoutListener: View.OnLayoutChangeListener? = null
    private var surfaceDetached: Boolean = false
    private var isInitialized: Boolean = false
    private var hasEmittedCompleted: Boolean = false
    private var telemetryPollTick: Int = 0

    private var subtitleDelayMs: Int = 0
    private val subtitleDelayScheduler = FiraSubtitleDelayScheduler(mainHandler) { cues ->
        subtitleView?.setCues(cues)
    }
    private val subtitleParserFactory = FiraOffsetSubtitleParserFactory(
        onCueStartMs = { startMs -> subtitleDelayScheduler.recordSubtitleCueStart(startMs) },
    )

    private val lifecycleTracker = FiraMedia3LifecycleTracker(onEmitEvent = ::emitEvent)
    private val trackManager = FiraMedia3TrackManager(onEmitEvent = ::emitEvent)
    private val sourceBuilder = FiraMedia3SourceBuilder(activity, subtitleParserFactory)
    private val audioPipeline = FiraMedia3AudioPipeline(activity, sourceBuilder)
    private val presentation = FiraMedia3VideoPresentation(activity, mainHandler)
    private val methodRouter = FiraMedia3MethodRouter(mainHandler, this)
    private val telemetry: FiraMedia3TelemetryCollector = FiraMedia3TelemetryCollector(
        mainHandler = mainHandler,
        presentation = presentation,
        subtitleDelayScheduler = subtitleDelayScheduler,
        generationProvider = { lifecycleTracker.generation },
        isInitializedProvider = { isInitialized },
        playerProvider = { player },
        onVideoFormatChanged = ::updateWindowColorModeForCurrentVideo,
        onAudioFormatChanged = { format -> audioPipeline.applyVolumeAndBoost(player, format) },
        onEmitEvent = ::emitEvent,
    )

    private var currentMediaUri: String? = null
    private var currentHeaders: Map<String, String> = emptyMap()
    private var currentAllowInsecureTls: Boolean = false
    private var currentCacheEnabled: Boolean = false
    private var currentCacheMaxBytes: Long = 0L

    init {
        surfaceCoordinator.registerOwner(this)
    }

    override val surfaceBackend: FiraVideoSurfaceBackend
        get() = FiraVideoSurfaceBackend.MEDIA3

    override val activeVideoSurfaceView: SurfaceView?
        get() = surfaceView

    override val activeSurfaceContainer: ViewGroup?
        get() = surfaceContainer

    val hasActiveUnderlay: Boolean
        get() = isInitialized || surfaceContainer != null

    override fun onSurfaceOwnershipRevoked() = dispose()

    override fun onCoordinatorResume() {
        if (!isInitialized) return
        val sv = surfaceView ?: return
        try {
            updateWindowColorModeForCurrentVideo()
            val exo = player
            if (exo != null && surfaceDetached && sv.holder?.surface?.isValid == true) {
                exo.setVideoSurfaceView(sv)
                surfaceDetached = false
                surfaceCoordinator.notifyVideoSurfaceRecreated(FiraVideoSurfaceBackend.MEDIA3)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "onCoordinatorResume surface recovery warning: ${t.message}")
        }
    }

    override fun onCoordinatorPause(isInPip: Boolean) {
        if (!isInPip && surfaceView != null && player != null) {
            val holderSurface = surfaceView?.holder?.surface
            if (holderSurface == null || !holderSurface.isValid) {
                surfaceDetached = true
            }
        }
    }

    override fun onCoordinatorPipModeChanged(isInPip: Boolean, newConfig: Configuration?) {
        if (isInitialized) presentation.applyVideoGeometry(aspectContainer)
    }

    override fun onCoordinatorConfigurationChanged(newConfig: Configuration) {
        if (isInitialized) presentation.applyVideoGeometry(aspectContainer)
    }

    override fun onCoordinatorTrimMemory(level: Int) {
        if (level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            Log.i(TAG, "onTrimMemory(level=$level) received")
            val exo = player
            if (exo == null || exo.playbackState == Player.STATE_IDLE) {
                sourceBuilder.releaseCacheRefIfHeld()
            }
        }
    }

    fun pauseIfPlaying(): Boolean {
        val exo = player ?: return false
        return if (exo.isPlaying || exo.playWhenReady) {
            exo.pause()
            true
        } else {
            false
        }
    }

    private val positionPoller = object : Runnable {
        override fun run() {
            val exo = player ?: return
            emitEvent(
                mapOf(
                    "type" to "position",
                    "generation" to lifecycleTracker.generation,
                    "positionMs" to exo.currentPosition.coerceAtLeast(0L),
                    "bufferedMs" to exo.bufferedPosition.coerceAtLeast(0L),
                    "durationMs" to exo.duration.takeIf { it != C.TIME_UNSET && it > 0L },
                ),
            )
            telemetryPollTick++
            if (telemetryPollTick % TELEMETRY_POLL_EVERY_TICKS == 0) {
                telemetry.emitTelemetrySnapshot()
            }
            if (isInitialized) {
                mainHandler.postDelayed(this, POSITION_POLL_MS)
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        if (events != null && isInitialized) {
            emitEvent(lifecycleTracker.currentSnapshotEvent())
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) =
        methodRouter.dispatch(call, result)

    internal fun initializeFromChannel(passthroughMode: String?): Boolean {
        if (passthroughMode != null) {
            audioPipeline.audioPassthroughMode = FiraMedia3PassthroughHelper.normalizeMode(passthroughMode)
        }
        return initializeInternal()
    }

    internal fun openFromChannel(req: FiraMedia3OpenRequest): Map<String, Any?> = openInternal(req)

    internal fun playFromChannel() {
        player?.setSeekParameters(SeekParameters.DEFAULT)
        player?.play()
    }

    internal fun pauseFromChannel() {
        player?.pause()
    }

    internal fun seekFromChannel(posMs: Long) {
        hasEmittedCompleted = false
        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true)
        player?.setSeekParameters(SeekParameters.DEFAULT)
        player?.seekTo(posMs.coerceAtLeast(0L))
    }

    internal fun setRateFromChannel(speed: Float) {
        audioPipeline.currentPlaybackSpeed = speed
        player?.playbackParameters = audioPipeline.buildPlaybackParameters()
    }

    internal fun setAudioChannelModeFromChannel(mode: String?) {
        val needsReconfigure = audioPipeline.configureChannelMode(mode)
        audioPipeline.applyOffloadPreferences(trackSelector)
        val exo = player
        if (needsReconfigure && exo != null && exo.playbackState != Player.STATE_IDLE && !currentMediaUri.isNullOrBlank()) {
            rebuildExoPlayerPreservingStateInternal(reloadCurrentMedia = true)
        } else {
            audioPipeline.applyVolumeAndBoost(player, telemetry.latestAudioInputFormat)
        }
    }

    internal fun setAudioPitchCorrectionFromChannel(enabled: Boolean) {
        audioPipeline.audioPitchCorrection = enabled
        player?.playbackParameters = audioPipeline.buildPlaybackParameters()
    }

    internal fun setVolumeFromChannel(volume: Float) {
        audioPipeline.requestedVolumeGain = volume
        audioPipeline.applyVolumeAndBoost(player, telemetry.latestAudioInputFormat)
        audioPipeline.applyOffloadPreferences(trackSelector)
    }

    internal fun setAudioEnhanceFromChannel(drc: Boolean, voiceBoost: Boolean, gainPercent: Float?) {
        audioPipeline.nightModeDrcEnabled = drc
        audioPipeline.voiceBoostEnabled = voiceBoost
        if (gainPercent != null && gainPercent.isFinite()) {
            audioPipeline.requestedVolumeGain = (gainPercent / 100f).coerceIn(0f, 2f)
        }
        audioPipeline.applyVolumeAndBoost(player, telemetry.latestAudioInputFormat)
        audioPipeline.applyOffloadPreferences(trackSelector)
    }

    internal fun setAudioPassthroughModeFromChannel(mode: String?) {
        val normalized = FiraMedia3PassthroughHelper.normalizeMode(mode)
        val needsSinkRebuild = normalized != audioPipeline.sinkBuiltPassthroughMode
        audioPipeline.audioPassthroughMode = normalized
        if (isInitialized && player != null && needsSinkRebuild) {
            val hasActiveMedia = !currentMediaUri.isNullOrBlank() && player?.playbackState != Player.STATE_IDLE
            rebuildExoPlayerPreservingStateInternal(reloadCurrentMedia = hasActiveMedia)
        } else {
            audioPipeline.applyOffloadPreferences(trackSelector)
        }
    }

    internal fun setAudioDelayMsFromChannel(delayMs: Int) {
        audioPipeline.setAudioDelayMs(delayMs)
        audioPipeline.applyOffloadPreferences(trackSelector)
    }

    internal fun setSubtitleDelayMsFromChannel(delayMs: Int) = applySubtitleDelayInternal(delayMs)

    internal fun seekToRelativeSubtitleCueFromChannel(delta: Int): Boolean {
        val exo = player ?: return false
        val targetMs = subtitleDelayScheduler.findRelativeCuePositionMs(
            exo.currentPosition.coerceAtLeast(0L),
            delta,
        ) ?: return false
        hasEmittedCompleted = false
        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true)
        exo.setSeekParameters(SeekParameters.EXACT)
        exo.seekTo(targetMs)
        return true
    }

    internal fun stepFrameFromChannel(forward: Boolean) = stepFrameInternal(forward)

    internal fun setBoxFitFromChannel(mode: Int) = presentation.applyBoxFit(aspectContainer, mode)

    internal fun setAspectRatioFromChannel(preset: String, ratio: Float?) =
        presentation.applyAspectRatio(aspectContainer, preset, ratio)

    internal fun setVideoZoomFromChannel(scale: Float) {
        presentation.videoZoomScale = scale
        if (presentation.videoZoomScale <= 1.01f) {
            presentation.videoPanX = 0f
            presentation.videoPanY = 0f
        }
        presentation.applyVideoGeometry(aspectContainer)
    }

    internal fun setVideoMirrorFromChannel(horizontal: Boolean, vertical: Boolean) {
        presentation.videoMirrorHorizontal = horizontal
        presentation.videoMirrorVertical = vertical
        presentation.applyVideoGeometry(aspectContainer)
    }

    internal fun setVideoPanFromChannel(panX: Float, panY: Float) {
        presentation.videoPanX = panX
        presentation.videoPanY = panY
        presentation.applyVideoGeometry(aspectContainer)
    }

    internal fun getCapabilitiesFromChannel(): Map<String, Boolean> = presentation.buildCapabilitiesMap()

    internal fun captureScreenshotFromChannel(result: MethodChannel.Result) {
        presentation.captureScreenshot(
            surfaceView = surfaceView,
            surfaceDetached = surfaceDetached,
            videoSize = player?.videoSize,
            latestVideoInputFormat = telemetry.latestVideoInputFormat,
            executorProvider = telemetry::getOrCreateScreenshotExecutor,
            result = result,
        )
    }

    internal fun selectAudioTrackFromChannel(id: String, hints: Media3TrackIdentityHint): Map<String, Any?> =
        trackManager.selectAudioTrack(trackSelector, id, hints, lifecycleTracker.generation).toMethodChannelMap()

    internal fun selectSubtitleTrackFromChannel(
        id: String,
        uri: String,
        title: String?,
        language: String?,
        format: String?,
        hints: Media3TrackIdentityHint,
    ): Map<String, Any?> {
        val res = if (uri.isNotEmpty()) {
            mountExternalSubtitleInternal(uri, title, language, format)
        } else {
            trackManager.selectSubtitleTrack(trackSelector, id, hints, lifecycleTracker.generation).also { r ->
                if (r.ok) {
                    subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true, clearCueIndex = true)
                }
            }
        }
        return res.toMethodChannelMap()
    }

    internal fun setExternalSubtitleFromChannel(
        uri: String,
        title: String?,
        language: String?,
        format: String?,
    ): Map<String, Any?> = mountExternalSubtitleInternal(uri, title, language, format).toMethodChannelMap()

    internal fun setSubtitleStyleFromChannel(call: MethodCall) {
        val spec = presentation.parseSubtitleStyleArgs(call)
        presentation.lastSubtitleStyle = spec
        presentation.applySubtitleStyle(subtitleView, spec)
    }

    internal fun setVisibleFromChannel(visible: Boolean) {
        surfaceContainer?.visibility = if (visible) View.VISIBLE else View.INVISIBLE
    }

    private fun initializeInternal(): Boolean {
        if (isInitialized && player != null) return true
        try {
            if (!surfaceCoordinator.acquireBackend(FiraVideoSurfaceBackend.MEDIA3, FiraWindowColorMode.DEFAULT)) {
                return false
            }
            val container = FrameLayout(activity).apply {
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                )
                setBackgroundColor(Color.BLACK)
                clipChildren = true
            }
            val arfl = AspectRatioFrameLayout(activity).apply {
                layoutParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    Gravity.CENTER,
                )
                resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            }
            val layoutListener = View.OnLayoutChangeListener { _, l, t, r, b, ol, ot, or, ob ->
                if ((r - l) != (or - ol) || (b - t) != (ob - ot)) {
                    presentation.applyVideoGeometry(aspectContainer)
                }
            }
            arfl.addOnLayoutChangeListener(layoutListener)
            aspectLayoutListener = layoutListener

            val sv = SurfaceView(activity).apply {
                layoutParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                )
            }
            val holderCallback = createSurfaceHolderCallback()
            sv.holder.addCallback(holderCallback)
            surfaceHolderCallback = holderCallback
            surfaceDetached = false

            val subView = SubtitleView(activity).apply {
                layoutParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                )
                setApplyEmbeddedStyles(true)
                setApplyEmbeddedFontSizes(true)
                setBottomPaddingFraction(0.08f)
            }

            arfl.addView(sv)
            container.addView(arfl)
            container.addView(subView)
            surfaceContainer = container
            aspectContainer = arfl
            surfaceView = sv
            subtitleView = subView

            if (!surfaceCoordinator.attachSurfaceContainer(FiraVideoSurfaceBackend.MEDIA3, container, sv)) {
                dispose()
                return false
            }

            val (exo, selector, bwMeter) = audioPipeline.createConfiguredExoPlayer()
            exo.setVideoSurfaceView(sv)
            exo.addListener(playerListener)
            exo.addAnalyticsListener(telemetry.analyticsListener)

            trackSelector = selector
            telemetry.bandwidthMeter = bwMeter
            player = exo
            telemetry.resetCounters()
            telemetryPollTick = 0
            hasEmittedCompleted = false
            presentation.resetGeometry()
            isInitialized = true

            presentation.applySubtitleStyle(subtitleView, presentation.lastSubtitleStyle)
            audioPipeline.applyVolumeAndBoost(exo, telemetry.latestAudioInputFormat)
            lifecycleTracker.onInitialized()

            mainHandler.removeCallbacks(positionPoller)
            mainHandler.postDelayed(positionPoller, POSITION_POLL_MS)
            return true
        } catch (t: Throwable) {
            Log.e(TAG, "initializeInternal failed", t)
            dispose()
            return false
        }
    }

    private fun createSurfaceHolderCallback(): SurfaceHolder.Callback = object : SurfaceHolder.Callback {
        override fun surfaceCreated(holder: SurfaceHolder) {
            val activeSv = surfaceView ?: return
            if (!surfaceCoordinator.onSurfaceCreated(FiraVideoSurfaceBackend.MEDIA3, activeSv, surfaceContainer)) {
                return
            }
            val activeExo = player
            if (activeExo != null && surfaceDetached) {
                try {
                    activeExo.setVideoSurfaceView(activeSv)
                } catch (_: Throwable) {
                }
                surfaceDetached = false
            }
        }

        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            surfaceCoordinator.onSurfaceChanged(FiraVideoSurfaceBackend.MEDIA3, surfaceView, surfaceContainer)
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) {
            surfaceDetached = true
            try {
                player?.clearVideoSurfaceView(surfaceView)
            } catch (_: Throwable) {
            }
            surfaceCoordinator.onSurfaceDestroyed(FiraVideoSurfaceBackend.MEDIA3)
        }
    }

    private fun rebuildExoPlayerPreservingStateInternal(reloadCurrentMedia: Boolean): Boolean {
        val oldExo = player ?: return false
        val sv = surfaceView ?: return false
        return try {
            val savedPositionMs = oldExo.currentPosition.coerceAtLeast(0L)
            val wasPlaying = oldExo.playWhenReady
            val savedParams = audioPipeline.buildPlaybackParameters()
            val oldSelectorParams = trackSelector?.parameters

            audioPipeline.releaseEffects()
            try {
                oldExo.removeListener(playerListener)
                oldExo.removeAnalyticsListener(telemetry.analyticsListener)
                oldExo.clearVideoSurfaceView(sv)
                oldExo.stop()
                oldExo.release()
            } catch (_: Throwable) {
            }
            player = null
            trackSelector = null
            telemetry.bandwidthMeter = null

            val (newExo, newSelector, newBwMeter) = audioPipeline.createConfiguredExoPlayer()
            if (oldSelectorParams != null) {
                newSelector.setParameters(
                    oldSelectorParams.buildUpon()
                        .setAudioOffloadPreferences(
                            FiraMedia3PassthroughHelper.buildAudioOffloadPreferences(
                                mode = audioPipeline.audioPassthroughMode,
                                hasPcmProcessing = audioPipeline.hasActivePcmAudioProcessing(),
                            ),
                        ),
                )
            }
            if (!surfaceDetached && sv.holder?.surface?.isValid == true) {
                newExo.setVideoSurfaceView(sv)
            }
            newExo.addListener(playerListener)
            newExo.addAnalyticsListener(telemetry.analyticsListener)
            newExo.playbackParameters = savedParams

            trackSelector = newSelector
            telemetry.bandwidthMeter = newBwMeter
            player = newExo
            audioPipeline.applyVolumeAndBoost(newExo, telemetry.latestAudioInputFormat)

            if (reloadCurrentMedia && !currentMediaUri.isNullOrBlank()) {
                val mediaSource = buildCurrentMediaSource(trackManager.pendingSelectExternalSubtitleId)
                if (mediaSource != null) {
                    hasEmittedCompleted = false
                    subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true)
                    newExo.setMediaSource(mediaSource, savedPositionMs)
                    newExo.playWhenReady = wasPlaying
                    newExo.prepare()
                }
            }
            true
        } catch (t: Throwable) {
            Log.e(TAG, "rebuildExoPlayerPreservingStateInternal failed", t)
            false
        }
    }

    private fun openInternal(req: FiraMedia3OpenRequest): Map<String, Any?> {
        val openGen = lifecycleTracker.beginOpen()
        val exo = player ?: return lifecycleTracker.buildOpenRejectedResponse(
            openGen,
            "NOT_INITIALIZED",
            "Media3 player is not initialized",
        )
        if (req.rawUri.isEmpty()) {
            return lifecycleTracker.buildOpenRejectedResponse(openGen, "INVALID_URI", "Media URI is empty")
        }
        return try {
            exo.stop()
            exo.clearMediaItems()
            exo.setSeekParameters(SeekParameters.DEFAULT)
            sourceBuilder.releaseCacheRefIfNeeded(req.rawUri, req.cacheEnabled, req.cacheMaxBytes, currentCacheMaxBytes)

            telemetry.resetCounters()
            telemetryPollTick = 0
            hasEmittedCompleted = false
            presentation.naturalVideoAspectRatio = null
            trackManager.resetForOpen(
                initialAudioIndex = req.initialAudioIndex,
                initialSubtitleIndex = req.initialSubtitleIndex,
                initialAudioIdentity = req.initialAudioIdentity,
                initialSubtitleIdentity = req.initialSubtitleIdentity,
            )
            surfaceCoordinator.setWindowColorMode(FiraVideoSurfaceBackend.MEDIA3, FiraWindowColorMode.DEFAULT)
            subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true, clearCueIndex = true)

            if (req.audioPassthroughMode != null) {
                audioPipeline.audioPassthroughMode = FiraMedia3PassthroughHelper.normalizeMode(req.audioPassthroughMode)
            }
            if (audioPipeline.audioPassthroughMode != audioPipeline.sinkBuiltPassthroughMode) {
                rebuildExoPlayerPreservingStateInternal(reloadCurrentMedia = false)
            }
            val activeExo = player ?: return lifecycleTracker.buildOpenRejectedResponse(
                openGen,
                "PLAYER_REBUILD_FAILED",
                "Media3 player became unavailable during open",
            )

            trackSelector?.let { sel ->
                sel.setParameters(
                    sel.buildUponParameters()
                        .clearOverrides()
                        .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, req.initialSubtitleIndex == -1)
                        .setAudioOffloadPreferences(
                            FiraMedia3PassthroughHelper.buildAudioOffloadPreferences(
                                mode = audioPipeline.audioPassthroughMode,
                                hasPcmProcessing = audioPipeline.hasActivePcmAudioProcessing(),
                            ),
                        ),
                )
            }

            currentMediaUri = req.rawUri
            currentHeaders = req.headers
            currentAllowInsecureTls = req.allowInsecureTls
            currentCacheEnabled = req.cacheEnabled
            currentCacheMaxBytes = req.cacheMaxBytes

            for (sub in req.externalSubtitles) {
                val subUriRaw = sub["uri"]?.toString()?.trim().orEmpty()
                if (subUriRaw.isEmpty()) continue
                val mime = sourceBuilder.guessSubtitleMime(subUriRaw, sub["format"]?.toString())
                    ?: MimeTypes.APPLICATION_SUBRIP
                trackManager.addExternalSubtitleSpec(
                    uri = subUriRaw,
                    title = sub["title"]?.toString(),
                    language = sub["language"]?.toString(),
                    mimeType = mime,
                )
            }

            var initialSelectedSubId: String? = null
            val desiredSubUri = if (req.initialSubtitleIndex != -1) req.selectedExternalSubUri else null
            if (desiredSubUri != null) {
                trackManager.clearPendingInitialSubtitle()
                val (targetSpec, _) = trackManager.upsertExternalSubtitleSpec(
                    uri = desiredSubUri,
                    title = null,
                    language = null,
                    mimeType = sourceBuilder.guessSubtitleMime(desiredSubUri, null) ?: MimeTypes.APPLICATION_SUBRIP,
                )
                initialSelectedSubId = targetSpec.id
                trackManager.pendingSelectExternalSubtitleId = targetSpec.id
                telemetry.indexLocalExternalSubtitleCuesAsync(targetSpec.uri)
            }

            val mediaSource = buildCurrentMediaSource(initialSelectedSubId)
                ?: return lifecycleTracker.buildOpenRejectedResponse(
                    openGen,
                    "SOURCE_BUILD_FAILED",
                    "Failed to build Media3 MediaSource",
                )
            activeExo.setMediaSource(mediaSource, req.startPositionMs.coerceAtLeast(0L))
            activeExo.playWhenReady = req.autoPlay
            activeExo.prepare()
            audioPipeline.applyVolumeAndBoost(activeExo, telemetry.latestAudioInputFormat)
            telemetry.launchBackgroundChapterProbe(req.rawUri, req.headers, req.allowInsecureTls)
            lifecycleTracker.buildOpenAcceptedResponse(openGen)
        } catch (t: Throwable) {
            Log.e(TAG, "openInternal failed", t)
            val msg = t.message ?: "Media3 open failed"
            emitEvent(mapOf("type" to "error", "generation" to openGen, "code" to "OPEN_EXCEPTION", "message" to msg))
            lifecycleTracker.buildOpenRejectedResponse(openGen, "OPEN_EXCEPTION", msg)
        }
    }

    private fun buildCurrentMediaSource(selectedExternalSubId: String?) =
        currentMediaUri?.takeIf { it.isNotBlank() }?.let { rawUri ->
            sourceBuilder.buildMediaSource(
                rawUri = rawUri,
                headers = currentHeaders,
                allowInsecureTls = currentAllowInsecureTls,
                cacheEnabled = currentCacheEnabled,
                cacheMaxBytes = currentCacheMaxBytes,
                externalSubtitles = trackManager.externalSubtitles,
                selectedExternalSubId = selectedExternalSubId,
            )
        }

    private fun mountExternalSubtitleInternal(
        subUriRaw: String,
        title: String?,
        language: String?,
        formatHint: String? = null,
    ): Media3TrackSelectionResult {
        val gen = lifecycleTracker.generation
        val exo = player ?: return Media3TrackSelectionResult(
            Media3TrackSelectionStatus.BACKEND_REJECTED,
            subUriRaw.ifEmpty { null },
            "Media3 player is not initialized",
            gen,
        )
        if (currentMediaUri.isNullOrBlank() || subUriRaw.isBlank()) {
            return Media3TrackSelectionResult(
                Media3TrackSelectionStatus.BACKEND_REJECTED,
                subUriRaw.ifEmpty { null },
                "Cannot mount external subtitle without an active media URI and subtitle URI",
                gen,
            )
        }
        if (Media3TrackIdentityMatcher.isUnsupportedBitmapSubtitle(subUriRaw, formatHint)) {
            return Media3TrackSelectionResult(
                Media3TrackSelectionStatus.UNSUPPORTED,
                subUriRaw,
                "Bitmap subtitle format ($formatHint) is not supported by Media3",
                gen,
            )
        }
        trackManager.clearPendingInitialSubtitle()
        return try {
            val mime = sourceBuilder.guessSubtitleMime(subUriRaw, formatHint) ?: MimeTypes.APPLICATION_SUBRIP
            val existing = trackManager.externalSubtitles.firstOrNull { it.uri.equals(subUriRaw, ignoreCase = true) }
            val selector = trackSelector
            if (existing != null && selector != null) {
                val zeroReloadResult = trackManager.selectLoadedExternalSubtitleWithoutReload(
                    exo.currentTracks,
                    selector,
                    existing,
                    gen,
                )
                if (zeroReloadResult != null) {
                    if (zeroReloadResult.ok) {
                        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true, clearCueIndex = true)
                        telemetry.indexLocalExternalSubtitleCuesAsync(existing.uri)
                    }
                    return zeroReloadResult
                }
            }

            val (spec, _) = trackManager.upsertExternalSubtitleSpec(subUriRaw, title, language, mime)
            val savedPositionMs = exo.currentPosition.coerceAtLeast(0L)
            val wasPlaying = exo.playWhenReady
            val savedParams = exo.playbackParameters

            val updatedSource = buildCurrentMediaSource(spec.id)
                ?: return Media3TrackSelectionResult(
                    Media3TrackSelectionStatus.BACKEND_REJECTED,
                    spec.id,
                    "Failed to rebuild MediaSource for external subtitle",
                    gen,
                )
            trackManager.recordPendingExternalMountConfirmation(spec, gen)
            hasEmittedCompleted = false
            subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true, clearCueIndex = true)
            telemetry.indexLocalExternalSubtitleCuesAsync(subUriRaw)

            trackSelector?.let { sel ->
                sel.setParameters(
                    sel.buildUponParameters()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                        .clearOverridesOfType(C.TRACK_TYPE_TEXT),
                )
            }

            exo.stop()
            exo.clearMediaItems()
            surfaceView?.let { sv ->
                if (sv.holder?.surface?.isValid == true) {
                    exo.setVideoSurfaceView(sv)
                }
            }
            exo.setMediaSource(updatedSource, savedPositionMs)
            exo.playbackParameters = savedParams
            exo.playWhenReady = wasPlaying
            exo.prepare()
            Media3TrackSelectionResult(Media3TrackSelectionStatus.SELECTED, spec.id, "external_mounted", gen)
        } catch (t: Throwable) {
            Log.w(TAG, "mountExternalSubtitleInternal failed for $subUriRaw", t)
            Media3TrackSelectionResult(
                Media3TrackSelectionStatus.BACKEND_REJECTED,
                subUriRaw,
                t.message ?: "Failed to mount external subtitle",
                gen,
            )
        }
    }

    private fun updateWindowColorModeForCurrentVideo() {
        val format = player?.videoFormat ?: telemetry.latestVideoInputFormat
        surfaceCoordinator.setWindowColorMode(
            FiraVideoSurfaceBackend.MEDIA3,
            presentation.resolveWindowColorModeForFormat(format),
        )
    }

    private fun applySubtitleDelayInternal(rawDelayMs: Int) {
        val clamped = rawDelayMs.coerceIn(
            FiraSubtitleDelayScheduler.MIN_DELAY_MS,
            FiraSubtitleDelayScheduler.MAX_DELAY_MS,
        )
        val previous = subtitleDelayMs
        subtitleDelayMs = clamped
        val currentPosMs = player?.currentPosition?.coerceAtLeast(0L) ?: 0L
        if (clamped >= 0) {
            val wasNegative = subtitleParserFactory.negativeOffsetUs != 0L
            subtitleParserFactory.negativeOffsetUs = 0L
            subtitleDelayScheduler.setPositiveDelayMs(clamped.toLong(), currentPosMs)
            if (wasNegative) player?.seekTo(currentPosMs)
        } else {
            subtitleDelayScheduler.setPositiveDelayMs(0L, currentPosMs)
            subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true)
            subtitleParserFactory.negativeOffsetUs = clamped.toLong() * 1_000L
            if (clamped != previous) player?.seekTo(currentPosMs)
        }
    }

    private fun stepFrameInternal(forward: Boolean) {
        val exo = player ?: return
        exo.pause()
        val fps = exo.videoFormat?.frameRate?.takeIf { it.isFinite() && it > 1f && it <= 240f }
            ?: telemetry.latestVideoInputFormat?.frameRate?.takeIf { it.isFinite() && it > 1f && it <= 240f }
            ?: 24f
        val frameDurationMs = (1000.0 / fps.toDouble()).roundToLong().coerceIn(8L, 100L)
        val currentMs = exo.currentPosition.coerceAtLeast(0L)
        val durationMs = exo.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: Long.MAX_VALUE
        val targetMs = if (forward) (currentMs + frameDurationMs).coerceAtMost(durationMs)
        else (currentMs - frameDurationMs).coerceAtLeast(0L)
        hasEmittedCompleted = false
        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = false)
        exo.setSeekParameters(SeekParameters.EXACT)
        exo.seekTo(targetMs)
        emitEvent(
            mapOf(
                "type" to "position",
                "generation" to lifecycleTracker.generation,
                "positionMs" to targetMs,
                "bufferedMs" to exo.bufferedPosition.coerceAtLeast(targetMs),
                "durationMs" to exo.duration.takeIf { it != C.TIME_UNSET && it > 0L },
            ),
        )
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState != Player.STATE_ENDED) hasEmittedCompleted = false
            if (playbackState == Player.STATE_READY) {
                lifecycleTracker.onPlayerStateReady(isPlaying = player?.isPlaying == true)
            }
            emitPlaybackState()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            lifecycleTracker.onIsPlayingChanged(isPlaying, player?.playbackState == Player.STATE_READY)
            emitPlaybackState()
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) = emitPlaybackState()

        override fun onAudioSessionIdChanged(audioSessionId: Int) {
            audioPipeline.applyVolumeAndBoost(player, telemetry.latestAudioInputFormat)
        }

        override fun onRenderedFirstFrame() {
            val exo = player
            val size = exo?.videoSize
            lifecycleTracker.onRenderedFirstFrame(
                width = size?.width?.takeIf { it > 0 } ?: telemetry.latestVideoInputFormat?.width?.takeIf { it > 0 },
                height = size?.height?.takeIf { it > 0 } ?: telemetry.latestVideoInputFormat?.height?.takeIf { it > 0 },
                isPlaying = exo?.isPlaying == true,
            )
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width <= 0 || videoSize.height <= 0) return
            presentation.onVideoSizeChanged(aspectContainer, videoSize)
            val fps = player?.videoFormat?.frameRate?.takeIf { it > 0f }?.toDouble()
            updateWindowColorModeForCurrentVideo()
            lifecycleTracker.onVideoSizeChanged(videoSize.width, videoSize.height, player?.isPlaying == true)
            emitEvent(
                mapOf(
                    "type" to "videoSize",
                    "generation" to lifecycleTracker.generation,
                    "width" to videoSize.width,
                    "height" to videoSize.height,
                    "fps" to fps,
                ),
            )
            telemetry.emitTelemetrySnapshot()
        }

        override fun onTracksChanged(tracks: Tracks) {
            val hasVideo = trackManager.onTracksChanged(tracks, trackSelector, lifecycleTracker.generation)
            lifecycleTracker.onTracksUpdated(hasVideoTrack = hasVideo)
            val exo = player
            if (!hasVideo && exo != null && exo.playbackState == Player.STATE_READY) {
                lifecycleTracker.onPlayerStateReady(isPlaying = exo.isPlaying)
            }
            telemetry.emitTelemetrySnapshot()
        }

        override fun onCues(cueGroup: CueGroup) {
            subtitleDelayScheduler.onIncomingCues(cueGroup.cues, player?.currentPosition?.coerceAtLeast(0L) ?: 0L)
        }

        override fun onMetadata(metadata: Metadata) {
            if (telemetry.hasEmittedChaptersForCurrentMedia) return
            val id3Chapters = FiraMedia3ChapterExtractor.extractFromMetadata(metadata)
            if (id3Chapters.isNotEmpty()) telemetry.emitChaptersSnapshot(id3Chapters)
        }

        override fun onPlayerError(error: PlaybackException) {
            Log.w(TAG, "Media3 PlaybackException (${error.errorCodeName}): ${error.message}")
            audioPipeline.releaseEffects()
            val formattedMessage = "${error.errorCodeName}: ${error.message ?: "decoder error"}"
            lifecycleTracker.onError(error.errorCodeName, formattedMessage)
            emitEvent(
                mapOf(
                    "type" to "error",
                    "generation" to lifecycleTracker.generation,
                    "code" to error.errorCodeName,
                    "message" to formattedMessage,
                ),
            )
        }
    }

    private fun emitPlaybackState() {
        val exo = player ?: return
        val isEnded = exo.playbackState == Player.STATE_ENDED
        val emitCompletedNow = isEnded && !hasEmittedCompleted
        if (emitCompletedNow) hasEmittedCompleted = true
        emitEvent(
            mapOf(
                "type" to "state",
                "generation" to lifecycleTracker.generation,
                "playing" to exo.isPlaying,
                "playWhenReady" to exo.playWhenReady,
                "buffering" to (exo.playbackState == Player.STATE_BUFFERING),
                "completed" to emitCompletedNow,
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

    fun dispose() {
        if (isInitialized || player != null || surfaceContainer != null) {
            lifecycleTracker.onDisposing()
        }
        isInitialized = false
        mainHandler.removeCallbacks(positionPoller)
        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = false)
        subtitleParserFactory.negativeOffsetUs = 0L
        subtitleDelayMs = 0
        trackManager.clearAll()
        currentMediaUri = null
        currentHeaders = emptyMap()
        currentAllowInsecureTls = false
        hasEmittedCompleted = false
        telemetryPollTick = 0
        presentation.resetGeometry()
        aspectLayoutListener?.let { listener ->
            try {
                aspectContainer?.removeOnLayoutChangeListener(listener)
            } catch (_: Throwable) {
            }
        }
        aspectLayoutListener = null

        audioPipeline.releaseEffects()

        val exo = player
        player = null
        if (exo != null) {
            try {
                exo.removeListener(playerListener)
                exo.removeAnalyticsListener(telemetry.analyticsListener)
                exo.clearVideoSurfaceView(surfaceView)
                exo.stop()
                exo.release()
            } catch (_: Throwable) {
            }
        }
        telemetry.dispose()
        trackSelector = null
        sourceBuilder.releaseCacheRefIfHeld()

        val cb = surfaceHolderCallback
        surfaceHolderCallback = null
        if (cb != null) {
            try {
                surfaceView?.holder?.removeCallback(cb)
            } catch (_: Throwable) {
            }
        }
        surfaceDetached = false

        val container = surfaceContainer
        surfaceContainer = null
        aspectContainer = null
        surfaceView = null
        subtitleView = null

        surfaceCoordinator.releaseBackend(FiraVideoSurfaceBackend.MEDIA3, container)
    }
}
