package dev.fira.fira_player

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Typeface
import android.hardware.display.DisplayManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.TypedValue
import android.view.Display
import android.view.Gravity
import android.view.PixelCopy
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.Metadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.FileDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * Process-wide ref-counted holder for Media3 [SimpleCache] in `cacheDir/fira_media3_cache`.
 *
 * Media3 forbids creating two live [SimpleCache] instances on the same directory, so all
 * [FiraMedia3Controller] instances share one synchronized holder and release it cleanly
 * once no controller is actively using disk caching (which also allows Settings cache-clear
 * to delete `fira_media3_cache` without locked file handles).
 */
@OptIn(UnstableApi::class)
internal object FiraMedia3CacheHolder {
    private const val TAG = "FiraMedia3Cache"
    const val CACHE_DIR_NAME = "fira_media3_cache"
    private const val MIN_CACHE_BYTES = 64L * 1024L * 1024L // 64 MiB
    private const val DEFAULT_CACHE_BYTES = 1024L * 1024L * 1024L // 1 GiB
    private const val MAX_CACHE_BYTES = 16L * 1024L * 1024L * 1024L // 16 GiB

    private val lock = Any()
    private var cache: SimpleCache? = null
    private var dbProvider: StandaloneDatabaseProvider? = null
    private var configuredMaxBytes: Long = 0L
    private var refCount: Int = 0

    fun acquire(context: Context, requestedMaxBytes: Long): SimpleCache? = synchronized(lock) {
        val targetBytes = if (requestedMaxBytes > 0L) {
            requestedMaxBytes.coerceIn(MIN_CACHE_BYTES, MAX_CACHE_BYTES)
        } else {
            DEFAULT_CACHE_BYTES
        }
        val appCtx = context.applicationContext
        val cacheDir = File(appCtx.cacheDir, CACHE_DIR_NAME)

        // Only recreate an existing cache when idle (refCount == 0); never release out from under an active holder.
        if (cache != null && refCount == 0 && (!cacheDir.exists() || configuredMaxBytes != targetBytes)) {
            releaseInternalLocked()
        }

        if (cache == null) {
            try {
                if (!cacheDir.exists()) {
                    cacheDir.mkdirs()
                }
                val db = StandaloneDatabaseProvider(appCtx)
                val evictor = LeastRecentlyUsedCacheEvictor(targetBytes)
                cache = SimpleCache(cacheDir, evictor, db)
                dbProvider = db
                configuredMaxBytes = targetBytes
            } catch (t: Throwable) {
                Log.w(TAG, "Failed to initialize Media3 SimpleCache; falling back to uncached DataSource", t)
                releaseInternalLocked()
                return@synchronized null
            }
        }

        refCount++
        return@synchronized cache
    }

    fun releaseRef() = synchronized(lock) {
        if (refCount > 0) {
            refCount--
        }
        if (refCount == 0) {
            releaseInternalLocked()
        }
    }

    private fun releaseInternalLocked() {
        try {
            cache?.release()
        } catch (_: Throwable) {
        }
        cache = null
        dbProvider = null
        configuredMaxBytes = 0L
    }
}

/**
 * Native Android Media3 / ExoPlayer backend rendered onto a hardware SurfaceView
 * beneath Flutter's transparent UI layer.
 *
 * Uses the device's native `video/dolby-vision` and 10-bit HDR10/HLG MediaCodec
 * pipelines after the Dart resolver has selected the backend. A decoder MIME
 * entry alone is not treated as proof of Profile 5 RPU reshaping, so unverified
 * Profile 5 streams stay on the libmpv/libplacebo path in automatic mode.
 */
@OptIn(UnstableApi::class)
class FiraMedia3Controller(
    private val activity: Activity,
    private val onBeforeAttach: (() -> Unit)? = null,
    private val shouldRestoreFlutterZOrder: (() -> Boolean)? = null,
    private val onVideoSurfaceRecreated: (() -> Unit)? = null,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val TAG = "FiraMedia3Controller"
        const val METHOD_CHANNEL = "dev.fira.player/media3"
        const val EVENT_CHANNEL = "dev.fira.player/media3_events"
        private const val POSITION_POLL_MS = 250L
        private const val TELEMETRY_POLL_EVERY_TICKS = 4
        private val DV_DECODER_TOKEN_RE = Regex(
            """(^|[._-])(dv|dolby|dovi)($|[._-])""",
            RegexOption.IGNORE_CASE,
        )
    }

    private data class ExternalSubtitleSpec(
        val id: String,
        val uri: String,
        val title: String?,
        val language: String?,
        val mimeType: String,
    )

    private data class SubtitleStyleSpec(
        val fontSizeSp: Float = 20f,
        val bold: Boolean = false,
        val fontFamily: String = "",
        val foregroundColor: Int = Color.WHITE,
        val backgroundColor: Int = Color.TRANSPARENT,
        val windowColor: Int = Color.TRANSPARENT,
        val edgeType: Int = CaptionStyleCompat.EDGE_TYPE_OUTLINE,
        val edgeColor: Int = Color.BLACK,
        val bottomPaddingFraction: Float = 0.08f,
        val applyEmbeddedStyles: Boolean = true,
        val hdrBrightness: Float = 1.0f,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private var player: ExoPlayer? = null
    private var trackSelector: DefaultTrackSelector? = null
    private var surfaceContainer: FrameLayout? = null
    private var aspectContainer: AspectRatioFrameLayout? = null
    private var surfaceView: SurfaceView? = null
    private var subtitleView: SubtitleView? = null
    private var surfaceHolderCallback: SurfaceHolder.Callback? = null
    private var surfaceDetached: Boolean = false
    private var activityPaused: Boolean = false

    val activeVideoSurfaceView: SurfaceView?
        get() = surfaceView

    val hasActiveUnderlay: Boolean
        get() = isInitialized || surfaceContainer != null

    fun pauseIfPlaying(): Boolean {
        val exo = player ?: return false
        return if (exo.isPlaying || exo.playWhenReady) {
            exo.pause()
            true
        } else {
            false
        }
    }

    fun onActivityPause(isInPip: Boolean) {
        activityPaused = true
        if (!isInPip && surfaceView != null && player != null) {
            // Leave surface attachment to SurfaceHolder.Callback.surfaceDestroyed so
            // multi-window / split-screen playback stays visible while paused.
            val holderSurface = surfaceView?.holder?.surface
            if (holderSurface == null || !holderSurface.isValid) {
                surfaceDetached = true
            }
        }
    }

    fun onActivityResume() {
        activityPaused = false
        if (!isInitialized) return
        val sv = surfaceView ?: return
        val container = surfaceContainer ?: return
        try {
            applyWindowColorModeForCurrentContent()
            FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(sv)
            val contentView = activity.findViewById<ViewGroup>(android.R.id.content)
            if (contentView != null) {
                FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(contentView, container)
            }
            val exo = player
            if (exo != null && surfaceDetached && sv.holder?.surface?.isValid == true) {
                exo.setVideoSurfaceView(sv)
                surfaceDetached = false
                onVideoSurfaceRecreated?.invoke()
            }
        } catch (t: Throwable) {
            Log.w(TAG, "onActivityResume surface recovery warning: ${t.message}")
        }
    }

    fun onTrimMemory(level: Int) {
        if (level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            Log.i(TAG, "onTrimMemory(level=$level) received")
            val exo = player
            if (exo == null || exo.playbackState == Player.STATE_IDLE) {
                releaseCacheRefIfHeld()
            }
        }
    }

    private var currentVideoDecoderName: String? = null
    private var currentAudioDecoderName: String? = null
    private var droppedFramesTotal: Int = 0
    private var isInitialized: Boolean = false
    private var previousColorMode: Int? = null
    private var windowHdrContentActive: Boolean = false
    private var hasEmittedCompleted: Boolean = false

    // Live Stats HUD telemetry & bandwidth meter state.
    private var bandwidthMeter: DefaultBandwidthMeter? = null
    private var latestVideoInputFormat: Format? = null
    private var latestAudioInputFormat: Format? = null
    private var latestBandwidthBitrateBps: Double? = null
    private var latestNetworkSpeedBytesPerSec: Double? = null
    private var telemetryPollTick: Int = 0

    private fun applyWindowColorModeForCurrentContent() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val target = if (windowHdrContentActive) {
            ActivityInfo.COLOR_MODE_HDR
        } else {
            previousColorMode ?: ActivityInfo.COLOR_MODE_DEFAULT
        }
        if (activity.window.colorMode != target) {
            activity.window.colorMode = target
        }
    }

    private fun updateWindowColorModeForCurrentVideo() {
        val format = player?.videoFormat ?: latestVideoInputFormat
        val mime = format?.sampleMimeType?.lowercase().orEmpty()
        val codecs = format?.codecs?.lowercase().orEmpty()
        val isDolbyVision = mime == MimeTypes.VIDEO_DOLBY_VISION ||
            codecs.startsWith("dvh1") ||
            codecs.startsWith("dvhe") ||
            codecs.startsWith("dav1") ||
            codecs.startsWith("dvav")
        windowHdrContentActive = isDolbyVision || ColorInfo.isTransferHdr(format?.colorInfo)
        applyWindowColorModeForCurrentContent()
    }

    // AudioFX (LoudnessEnhancer >100% + API 28+ DynamicsProcessing Night Mode DRC / Dialogue Boost),
    // HDMI/eARC passthrough mode, and BaseAudioProcessor audio-sync delay state.
    private var requestedVolumeGain: Float = 1.0f
    private var nightModeDrcEnabled: Boolean = false
    private var voiceBoostEnabled: Boolean = false
    private var audioPassthroughMode: String = FiraMedia3PassthroughHelper.MODE_OFF
    private var sinkBuiltPassthroughMode: String = FiraMedia3PassthroughHelper.MODE_OFF
    private var audioChannelMode: String = FiraMedia3ChannelModeHelper.MODE_AUTO
    private var audioPitchCorrection: Boolean = true
    private var currentPlaybackSpeed: Float = 1.0f
    private val audioEffects = FiraMedia3AudioEffects()
    private val audioDelayProcessor = FiraAudioDelayProcessor()
    private val channelMixingProcessor = FiraMedia3ChannelModeHelper.createChannelMixingProcessor()

    // Subtitle sync delay (cue scheduler for positive delay + parser offset for negative delay).
    private var subtitleDelayMs: Int = 0
    private val subtitleDelayScheduler = FiraSubtitleDelayScheduler(mainHandler) { cues ->
        subtitleView?.setCues(cues)
    }
    private val subtitleParserFactory = FiraOffsetSubtitleParserFactory(
        onCueStartMs = { startMs -> subtitleDelayScheduler.recordSubtitleCueStart(startMs) },
    )

    // Chapter extraction state (ID3 CHAP + background MKV EBML SeekHead/Chapters probe).
    private var hasEmittedChaptersForCurrentMedia: Boolean = false
    private var chapterProbeGeneration: Long = 0L
    private val executorLock = Any()
    private var chapterProbeExecutor: java.util.concurrent.ExecutorService? = null

    // Aspect ratio & video geometry state (zoom + horizontal/vertical mirror + 2D pan).
    private var naturalVideoAspectRatio: Float? = null
    private var aspectRatioOverride: Float? = null
    private var videoZoomScale: Float = 1.0f
    private var videoMirrorHorizontal: Boolean = false
    private var videoMirrorVertical: Boolean = false
    private var videoPanX: Float = 0f
    private var videoPanY: Float = 0f
    private var aspectLayoutListener: View.OnLayoutChangeListener? = null
    private var screenshotExecutor: java.util.concurrent.ExecutorService? = null

    private fun getOrCreateChapterProbeExecutor(): java.util.concurrent.ExecutorService =
        synchronized(executorLock) {
            val existing = chapterProbeExecutor
            if (existing != null && !existing.isShutdown) {
                existing
            } else {
                Executors.newSingleThreadExecutor { runnable ->
                    Thread(runnable, "fira-media3-chapters").apply { isDaemon = true }
                }.also { chapterProbeExecutor = it }
            }
        }

    private fun getOrCreateScreenshotExecutor(): java.util.concurrent.ExecutorService =
        synchronized(executorLock) {
            val existing = screenshotExecutor
            if (existing != null && !existing.isShutdown) {
                existing
            } else {
                Executors.newSingleThreadExecutor { runnable ->
                    Thread(runnable, "fira-media3-screenshot").apply { isDaemon = true }
                }.also { screenshotExecutor = it }
            }
        }

    private fun shutdownBackgroundExecutors() {
        synchronized(executorLock) {
            chapterProbeExecutor?.shutdownNow()
            chapterProbeExecutor = null
            screenshotExecutor?.shutdownNow()
            screenshotExecutor = null
        }
    }

    // Subtitle style & runtime external subtitle sideloading state.
    private var lastSubtitleStyle: SubtitleStyleSpec = SubtitleStyleSpec()
    private var currentMediaUri: String? = null
    private var currentHeaders: Map<String, String> = emptyMap()
    private var currentAllowInsecureTls: Boolean = false
    private var currentCacheEnabled: Boolean = false
    private var currentCacheMaxBytes: Long = 0L
    private var activeSimpleCache: SimpleCache? = null
    private var holdsCacheRef: Boolean = false
    private val currentExternalSubtitles = ArrayList<ExternalSubtitleSpec>()
    private var nextExternalSubtitleOrdinal: Int = 1
    private var pendingSelectExternalSubtitleId: String? = null
    private var pendingInitialAudioIndex: Int? = null
    private var pendingInitialSubtitleIndex: Int? = null
    private var pendingTrackSnapshotSignature: String? = null
    private var pendingTrackSnapshotStableCount: Int = 0

    // Track ID -> (TrackGroup, track index inside group) for instant track switching.
    private val audioTrackMap = LinkedHashMap<String, Pair<Tracks.Group, Int>>()
    private val subtitleTrackMap = LinkedHashMap<String, Pair<Tracks.Group, Int>>()

    private val positionPoller = object : Runnable {
        override fun run() {
            val exo = player ?: return
            emitEvent(
                mapOf(
                    "type" to "position",
                    "positionMs" to exo.currentPosition.coerceAtLeast(0L),
                    "bufferedMs" to exo.bufferedPosition.coerceAtLeast(0L),
                    "durationMs" to exo.duration.takeIf { it != C.TIME_UNSET && it > 0L },
                ),
            )
            telemetryPollTick++
            if (telemetryPollTick % TELEMETRY_POLL_EVERY_TICKS == 0) {
                emitTelemetrySnapshot()
            }
            if (isInitialized) {
                mainHandler.postDelayed(this, POSITION_POLL_MS)
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> {
                val passthroughMode = call.argument<String>("audioPassthroughMode")
                mainHandler.post {
                    if (passthroughMode != null) {
                        audioPassthroughMode = FiraMedia3PassthroughHelper.normalizeMode(passthroughMode)
                    }
                    result.success(initializeInternal())
                }
            }
            "open" -> {
                val uri = call.argument<String>("uri")?.trim().orEmpty()
                @Suppress("UNCHECKED_CAST")
                val headers = (call.argument<Map<String, Any?>>("headers") ?: emptyMap())
                    .mapNotNull { (k, v) -> v?.toString()?.let { k to it } }
                    .toMap()
                val startPositionMs = (call.argument<Number>("startPositionMs")?.toLong()) ?: 0L
                val autoPlay = call.argument<Boolean>("autoPlay") ?: true
                @Suppress("UNCHECKED_CAST")
                val externalSubs = call.argument<List<Map<String, Any?>>>("externalSubtitles") ?: emptyList()
                val cacheEnabled = call.argument<Boolean>("cacheEnabled") ?: false
                val cacheMaxBytes = (call.argument<Number>("cacheMaxBytes")?.toLong()) ?: 0L
                val allowInsecureTls = call.argument<Boolean>("allowInsecureTls") ?: false
                val passthroughMode = call.argument<String>("audioPassthroughMode")
                val selectedExternalSubUri = call.argument<String>("selectedExternalSubUri")?.trim()?.takeIf { it.isNotEmpty() }
                val initialAudioIndex = call.argument<Number>("initialAudioIndex")?.toInt()
                val initialSubtitleIndex = call.argument<Number>("initialSubtitleIndex")?.toInt()
                mainHandler.post {
                    result.success(
                        openInternal(
                            rawUri = uri,
                            headers = headers,
                            startPositionMs = startPositionMs,
                            autoPlay = autoPlay,
                            externalSubtitles = externalSubs,
                            cacheEnabled = cacheEnabled,
                            cacheMaxBytes = cacheMaxBytes,
                            allowInsecureTls = allowInsecureTls,
                            audioPassthroughModeArg = passthroughMode,
                            selectedExternalSubUri = selectedExternalSubUri,
                            initialAudioIndex = initialAudioIndex,
                            initialSubtitleIndex = initialSubtitleIndex,
                        ),
                    )
                }
            }
            "play" -> {
                mainHandler.post {
                    player?.setSeekParameters(SeekParameters.DEFAULT)
                    player?.play()
                    result.success(true)
                }
            }
            "pause" -> {
                mainHandler.post {
                    player?.pause()
                    result.success(true)
                }
            }
            "seek" -> {
                val posMs = (call.argument<Number>("positionMs")?.toLong()) ?: 0L
                mainHandler.post {
                    hasEmittedCompleted = false
                    subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true)
                    player?.setSeekParameters(SeekParameters.DEFAULT)
                    player?.seekTo(posMs.coerceAtLeast(0L))
                    result.success(true)
                }
            }
            "setRate" -> {
                val speed = (call.argument<Number>("speed")?.toFloat())?.coerceIn(0.25f, 4.0f) ?: 1.0f
                mainHandler.post {
                    currentPlaybackSpeed = speed
                    player?.playbackParameters = FiraMedia3ChannelModeHelper.buildPlaybackParameters(
                        currentPlaybackSpeed,
                        audioPitchCorrection,
                    )
                    result.success(true)
                }
            }
            "setAudioChannelMode" -> {
                val mode = call.argument<String>("mode")
                mainHandler.post {
                    audioChannelMode = FiraMedia3ChannelModeHelper.normalizeMode(mode)
                    val needsReconfigure = FiraMedia3ChannelModeHelper.configureProcessor(
                        channelMixingProcessor,
                        audioChannelMode,
                    )
                    applyAudioOffloadPreferencesInternal()
                    val exo = player
                    if (needsReconfigure &&
                        exo != null &&
                        exo.playbackState != Player.STATE_IDLE &&
                        !currentMediaUri.isNullOrBlank()
                    ) {
                        // Rebuild DefaultAudioSink / ExoPlayer preserving position so the audio
                        // processing pipeline re-runs onConfigure() with the new output channel
                        // count (e.g. 2.0 downmix <-> 5.1/7.1 surround) without dropping channels.
                        rebuildExoPlayerPreservingStateInternal(reloadCurrentMedia = true)
                    } else {
                        applyVolumeAndBoostInternal()
                    }
                    result.success(true)
                }
            }
            "setAudioPitchCorrection" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                mainHandler.post {
                    audioPitchCorrection = enabled
                    player?.playbackParameters = FiraMedia3ChannelModeHelper.buildPlaybackParameters(
                        currentPlaybackSpeed,
                        audioPitchCorrection,
                    )
                    result.success(true)
                }
            }
            "setVolume" -> {
                val vol = (call.argument<Number>("volume")?.toFloat())?.coerceIn(0f, 2f) ?: 1f
                mainHandler.post {
                    requestedVolumeGain = vol
                    applyVolumeAndBoostInternal()
                    applyAudioOffloadPreferencesInternal()
                    result.success(true)
                }
            }
            "setAudioEnhance" -> {
                val drc = call.argument<Boolean>("nightModeDrc") ?: false
                val voiceBoost = call.argument<Boolean>("voiceBoost") ?: false
                val gainPercent = call.argument<Number>("gainPercent")?.toFloat()
                mainHandler.post {
                    nightModeDrcEnabled = drc
                    voiceBoostEnabled = voiceBoost
                    if (gainPercent != null && gainPercent.isFinite()) {
                        requestedVolumeGain = (gainPercent / 100f).coerceIn(0f, 2f)
                    }
                    applyVolumeAndBoostInternal()
                    applyAudioOffloadPreferencesInternal()
                    result.success(true)
                }
            }
            "setAudioPassthroughMode" -> {
                val mode = call.argument<String>("mode")
                mainHandler.post {
                    val normalized = FiraMedia3PassthroughHelper.normalizeMode(mode)
                    val needsSinkRebuild = normalized != sinkBuiltPassthroughMode
                    audioPassthroughMode = normalized
                    if (isInitialized && player != null && needsSinkRebuild) {
                        val hasActiveMedia = !currentMediaUri.isNullOrBlank() &&
                            player?.playbackState != Player.STATE_IDLE
                        rebuildExoPlayerPreservingStateInternal(reloadCurrentMedia = hasActiveMedia)
                    } else {
                        applyAudioOffloadPreferencesInternal()
                    }
                    result.success(true)
                }
            }
            "setAudioDelayMs" -> {
                val delayMs = (call.argument<Number>("delayMs")?.toInt()) ?: 0
                mainHandler.post {
                    audioDelayProcessor.setDelayMs(delayMs)
                    applyAudioOffloadPreferencesInternal()
                    result.success(true)
                }
            }
            "setSubtitleDelayMs" -> {
                val delayMs = (call.argument<Number>("delayMs")?.toInt()) ?: 0
                mainHandler.post {
                    applySubtitleDelayInternal(delayMs)
                    result.success(true)
                }
            }
            "seekToRelativeSubtitleCue" -> {
                val delta = (call.argument<Number>("delta")?.toInt()) ?: 0
                mainHandler.post {
                    val exo = player
                    if (exo == null) {
                        result.success(false)
                        return@post
                    }
                    val targetMs = subtitleDelayScheduler.findRelativeCuePositionMs(
                        exo.currentPosition.coerceAtLeast(0L),
                        delta,
                    )
                    if (targetMs != null) {
                        hasEmittedCompleted = false
                        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true)
                        exo.setSeekParameters(SeekParameters.EXACT)
                        exo.seekTo(targetMs)
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
            }
            "stepFrame" -> {
                val forward = call.argument<Boolean>("forward") ?: true
                mainHandler.post {
                    stepFrameInternal(forward)
                    result.success(true)
                }
            }
            "setBoxFit" -> {
                val mode = (call.argument<Number>("mode")?.toInt()) ?: 0
                mainHandler.post {
                    applyBoxFitInternal(mode)
                    result.success(true)
                }
            }
            "setAspectRatio" -> {
                val preset = call.argument<String>("preset")?.trim()?.lowercase().orEmpty()
                val ratio = call.argument<Number>("ratio")?.toFloat()
                mainHandler.post {
                    applyAspectRatioInternal(preset, ratio)
                    result.success(true)
                }
            }
            "setVideoZoom" -> {
                val scale = (call.argument<Number>("scale")?.toFloat())?.takeIf { it.isFinite() }?.coerceIn(0.5f, 3.0f) ?: 1.0f
                mainHandler.post {
                    videoZoomScale = scale
                    if (videoZoomScale <= 1.01f) {
                        videoPanX = 0f
                        videoPanY = 0f
                    }
                    applyVideoGeometryInternal()
                    result.success(true)
                }
            }
            "setVideoMirror" -> {
                val horizontal = call.argument<Boolean>("horizontal") ?: false
                val vertical = call.argument<Boolean>("vertical") ?: false
                mainHandler.post {
                    videoMirrorHorizontal = horizontal
                    videoMirrorVertical = vertical
                    applyVideoGeometryInternal()
                    result.success(true)
                }
            }
            "setVideoPan" -> {
                val panX = (call.argument<Number>("panX")?.toFloat())?.takeIf { it.isFinite() }?.coerceIn(-1f, 1f) ?: 0f
                val panY = (call.argument<Number>("panY")?.toFloat())?.takeIf { it.isFinite() }?.coerceIn(-1f, 1f) ?: 0f
                mainHandler.post {
                    videoPanX = panX
                    videoPanY = panY
                    applyVideoGeometryInternal()
                    result.success(true)
                }
            }
            "getCapabilities" -> {
                mainHandler.post {
                    result.success(buildCapabilitiesMap())
                }
            }
            "captureScreenshot" -> {
                mainHandler.post {
                    captureScreenshotInternal(result)
                }
            }
            "selectAudioTrack" -> {
                val id = call.argument<String>("id")?.trim().orEmpty()
                mainHandler.post {
                    selectAudioTrackInternal(id)
                    result.success(true)
                }
            }
            "selectSubtitleTrack" -> {
                val id = call.argument<String>("id")?.trim().orEmpty()
                val uri = call.argument<String>("uri")?.trim().orEmpty()
                val title = call.argument<String>("title")
                val language = call.argument<String>("language")
                val format = call.argument<String>("format")
                mainHandler.post {
                    if (uri.isNotEmpty()) {
                        result.success(mountExternalSubtitleInternal(uri, title, language, format))
                    } else {
                        selectSubtitleTrackInternal(id)
                        result.success(true)
                    }
                }
            }
            "setExternalSubtitle" -> {
                val uri = call.argument<String>("uri")?.trim().orEmpty()
                val title = call.argument<String>("title")
                val language = call.argument<String>("language")
                val format = call.argument<String>("format")
                mainHandler.post {
                    result.success(mountExternalSubtitleInternal(uri, title, language, format))
                }
            }
            "setSubtitleStyle" -> {
                val spec = parseSubtitleStyleArgs(call)
                mainHandler.post {
                    lastSubtitleStyle = spec
                    applySubtitleStyleInternal(spec)
                    result.success(true)
                }
            }
            "setVisible" -> {
                val visible = call.argument<Boolean>("visible") ?: true
                mainHandler.post {
                    surfaceContainer?.visibility = if (visible) View.VISIBLE else View.INVISIBLE
                    result.success(true)
                }
            }
            "dispose" -> {
                mainHandler.post {
                    dispose()
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun parseSubtitleStyleArgs(call: MethodCall): SubtitleStyleSpec {
        val fontSizeSp = (call.argument<Number>("fontSizeSp")?.toFloat())?.coerceIn(12f, 44f) ?: 20f
        val bold = call.argument<Boolean>("bold") ?: false
        val fontFamily = call.argument<String>("fontFamily")?.trim().orEmpty()
        val hdrBrightness = (call.argument<Number>("hdrBrightness")?.toFloat())?.coerceIn(0.25f, 1.0f) ?: 1.0f

        val fgRaw = call.argument<Number>("foregroundColor")?.toInt()
        val foregroundColor = if (fgRaw != null) {
            fgRaw
        } else {
            val luma = (255f * hdrBrightness).roundToInt().coerceIn(0, 255)
            Color.argb(255, luma, luma, luma)
        }

        val bgRaw = call.argument<Number>("backgroundColor")?.toInt()
        val backgroundColor = if (bgRaw != null) {
            bgRaw
        } else {
            val bgOpacity = (call.argument<Number>("bgOpacity")?.toFloat())?.coerceIn(0f, 0.85f) ?: 0f
            if (bgOpacity <= 0.001f) {
                Color.TRANSPARENT
            } else {
                Color.argb((bgOpacity * 255f).roundToInt().coerceIn(0, 255), 0, 0, 0)
            }
        }

        val windowColor = call.argument<Number>("windowColor")?.toInt() ?: Color.TRANSPARENT
        val edgeColor = call.argument<Number>("edgeColor")?.toInt() ?: Color.BLACK

        val edgeTypeName = call.argument<String>("edgeType")?.trim()?.lowercase()
        val edgeType = when (edgeTypeName) {
            "none" -> CaptionStyleCompat.EDGE_TYPE_NONE
            "outline" -> CaptionStyleCompat.EDGE_TYPE_OUTLINE
            "dropshadow", "drop_shadow", "shadow" -> CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW
            "raised" -> CaptionStyleCompat.EDGE_TYPE_RAISED
            "depressed" -> CaptionStyleCompat.EDGE_TYPE_DEPRESSED
            else -> {
                val outlineWidth = (call.argument<Number>("outlineWidth")?.toFloat()) ?: 2.5f
                val shadowOffset = (call.argument<Number>("shadowOffset")?.toFloat()) ?: 0f
                when {
                    outlineWidth > 0.1f -> CaptionStyleCompat.EDGE_TYPE_OUTLINE
                    shadowOffset > 0.1f -> CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW
                    else -> CaptionStyleCompat.EDGE_TYPE_NONE
                }
            }
        }

        val bottomPadding = (call.argument<Number>("bottomPaddingFraction")?.toFloat())
            ?.coerceIn(0.02f, 0.30f) ?: 0.08f
        val applyEmbeddedStyles = call.argument<Boolean>("applyEmbeddedStyles") ?: true

        return SubtitleStyleSpec(
            fontSizeSp = fontSizeSp,
            bold = bold,
            fontFamily = fontFamily,
            foregroundColor = foregroundColor,
            backgroundColor = backgroundColor,
            windowColor = windowColor,
            edgeType = edgeType,
            edgeColor = edgeColor,
            bottomPaddingFraction = bottomPadding,
            applyEmbeddedStyles = applyEmbeddedStyles,
            hdrBrightness = hdrBrightness,
        )
    }

    private fun initializeInternal(): Boolean {
        if (isInitialized && player != null) return true
        try {
            onBeforeAttach?.invoke()
            val contentView = activity.findViewById<ViewGroup>(android.R.id.content) ?: return false

            // Request wide-color / HDR window color mode on Android 8+ so SurfaceFlinger
            // engages the panel's 10-bit HDR / Dolby Vision display mode.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                previousColorMode = activity.window.colorMode
                windowHdrContentActive = false
                applyWindowColorModeForCurrentContent()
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
            val layoutListener = View.OnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
                if ((right - left) != (oldRight - oldLeft) || (bottom - top) != (oldBottom - oldTop)) {
                    applyVideoGeometryInternal()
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
            FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(sv)

            val holderCallback = object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) {
                    val activeSv = surfaceView ?: return
                    val activeContainer = surfaceContainer
                    FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(activeSv)
                    val rootContent = activity.findViewById<ViewGroup>(android.R.id.content)
                    if (rootContent != null && activeContainer != null) {
                        FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(rootContent, activeContainer)
                    }
                    val activeExo = player
                    if (activeExo != null && surfaceDetached) {
                        try {
                            activeExo.setVideoSurfaceView(activeSv)
                        } catch (_: Throwable) {
                        }
                        surfaceDetached = false
                    }
                    onVideoSurfaceRecreated?.invoke()
                }

                override fun surfaceChanged(
                    holder: SurfaceHolder,
                    format: Int,
                    width: Int,
                    height: Int,
                ) {
                    val activeContainer = surfaceContainer ?: return
                    val rootContent = activity.findViewById<ViewGroup>(android.R.id.content)
                    if (rootContent != null) {
                        FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(rootContent, activeContainer)
                    }
                }

                override fun surfaceDestroyed(holder: SurfaceHolder) {
                    surfaceDetached = true
                    val activeSv = surfaceView
                    try {
                        player?.clearVideoSurfaceView(activeSv)
                    } catch (_: Throwable) {
                    }
                }
            }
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

            // Insert at index 0 beneath Flutter's transparent FlutterSurfaceView.
            contentView.addView(container, 0)
            FiraFlutterOverlayHelper.ensureFlutterOverlayOnTop(contentView, container)

            surfaceContainer = container
            aspectContainer = arfl
            surfaceView = sv
            subtitleView = subView

            val (exo, selector, bwMeter) = createConfiguredExoPlayerInternal()
            exo.setVideoSurfaceView(sv)
            exo.addListener(playerListener)
            exo.addAnalyticsListener(analyticsListener)

            trackSelector = selector
            bandwidthMeter = bwMeter
            player = exo
            droppedFramesTotal = 0
            currentVideoDecoderName = null
            currentAudioDecoderName = null
            latestVideoInputFormat = null
            latestAudioInputFormat = null
            latestBandwidthBitrateBps = null
            latestNetworkSpeedBytesPerSec = null
            windowHdrContentActive = false
            applyWindowColorModeForCurrentContent()
            telemetryPollTick = 0
            hasEmittedCompleted = false
            naturalVideoAspectRatio = null
            aspectRatioOverride = null
            videoZoomScale = 1.0f
            videoMirrorHorizontal = false
            videoMirrorVertical = false
            videoPanX = 0f
            videoPanY = 0f
            isInitialized = true

            applySubtitleStyleInternal(lastSubtitleStyle)
            applyVolumeAndBoostInternal()

            mainHandler.removeCallbacks(positionPoller)
            mainHandler.postDelayed(positionPoller, POSITION_POLL_MS)
            return true
        } catch (t: Throwable) {
            Log.e(TAG, "initializeInternal failed", t)
            dispose()
            return false
        }
    }

    private fun createConfiguredExoPlayerInternal(): Triple<ExoPlayer, DefaultTrackSelector, DefaultBandwidthMeter> {
        val builtPassthroughMode = audioPassthroughMode
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()

        val selector = DefaultTrackSelector(activity).apply {
            setParameters(
                buildUponParameters()
                    .setAllowVideoMixedMimeTypeAdaptiveness(true)
                    .setAllowVideoNonSeamlessAdaptiveness(true)
                    .setExceedRendererCapabilitiesIfNecessary(true)
                    .setAudioOffloadPreferences(
                        FiraMedia3PassthroughHelper.buildAudioOffloadPreferences(
                            mode = builtPassthroughMode,
                            hasPcmProcessing = hasActivePcmAudioProcessing(),
                        ),
                    ),
            )
        }

        val renderersFactory = object : DefaultRenderersFactory(activity) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink {
                val caps = FiraMedia3PassthroughHelper.resolveAudioCapabilities(
                    context = context,
                    mode = builtPassthroughMode,
                    audioAttributes = audioAttributes,
                )
                @Suppress("DEPRECATION")
                val sinkBuilder = DefaultAudioSink.Builder(context)
                    .setAudioCapabilities(caps)
                return sinkBuilder
                    .setAudioProcessors(arrayOf(audioDelayProcessor, channelMixingProcessor))
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                    .build()
            }
        }
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
            .setEnableDecoderFallback(true)

        val loadControl = buildAdaptiveLoadControl()
        val bwMeter = DefaultBandwidthMeter.Builder(activity).build()

        // FiraMediaPlaybackService owns system AudioFocus; pass handleAudioFocus = false
        // here so ExoPlayer and FiraMediaPlaybackService do not self-evict each other.
        val exo = ExoPlayer.Builder(activity, renderersFactory)
            .setTrackSelector(selector)
            .setLoadControl(loadControl)
            .setBandwidthMeter(bwMeter)
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ false)
            .build()

        sinkBuiltPassthroughMode = builtPassthroughMode
        return Triple(exo, selector, bwMeter)
    }

    /**
     * Rebuilds the underlying [ExoPlayer] + [DefaultAudioSink] while keeping the native
     * SurfaceView hierarchy, SimpleCache reference, subtitle style, and playback position
     * intact so runtime passthrough (`AudioCapabilities`) and channel-count (`2ch <-> 5.1/7.1`)
     * changes take effect immediately.
     */
    private fun rebuildExoPlayerPreservingStateInternal(reloadCurrentMedia: Boolean): Boolean {
        val oldExo = player ?: return false
        val sv = surfaceView ?: return false
        return try {
            val savedPositionMs = oldExo.currentPosition.coerceAtLeast(0L)
            val wasPlaying = oldExo.playWhenReady
            val savedParams = FiraMedia3ChannelModeHelper.buildPlaybackParameters(
                currentPlaybackSpeed,
                audioPitchCorrection,
            )
            val oldSelectorParams = trackSelector?.parameters

            audioEffects.release()
            try {
                oldExo.removeListener(playerListener)
                oldExo.removeAnalyticsListener(analyticsListener)
                oldExo.clearVideoSurfaceView(sv)
                oldExo.stop()
                oldExo.release()
            } catch (_: Throwable) {
            }
            player = null
            trackSelector = null
            bandwidthMeter = null

            val (newExo, newSelector, newBwMeter) = createConfiguredExoPlayerInternal()
            if (oldSelectorParams != null) {
                newSelector.setParameters(
                    oldSelectorParams.buildUpon()
                        .setAudioOffloadPreferences(
                            FiraMedia3PassthroughHelper.buildAudioOffloadPreferences(
                                mode = audioPassthroughMode,
                                hasPcmProcessing = hasActivePcmAudioProcessing(),
                            ),
                        ),
                )
            }
            if (!surfaceDetached && sv.holder?.surface?.isValid == true) {
                newExo.setVideoSurfaceView(sv)
            }
            newExo.addListener(playerListener)
            newExo.addAnalyticsListener(analyticsListener)
            newExo.playbackParameters = savedParams

            trackSelector = newSelector
            bandwidthMeter = newBwMeter
            player = newExo
            applyVolumeAndBoostInternal()

            if (reloadCurrentMedia && !currentMediaUri.isNullOrBlank()) {
                val mediaSource = buildCurrentMediaSource(selectedExternalSubId = pendingSelectExternalSubtitleId)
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

    /**
     * Builds a RAM-aware [DefaultLoadControl] capped by byte budget so high-bitrate
     * 4K remux streams cannot trigger OOM kills on 1.5–2 GB Android TV boxes.
     */
    private fun buildAdaptiveLoadControl(): DefaultLoadControl {
        val am = activity.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        val isLowRam = am?.isLowRamDevice == true
        val memInfo = ActivityManager.MemoryInfo()
        val totalRamMb = try {
            if (am != null) {
                am.getMemoryInfo(memInfo)
                memInfo.totalMem / (1024L * 1024L)
            } else {
                0L
            }
        } catch (_: Throwable) {
            0L
        }
        val memoryClassMb = am?.memoryClass ?: 128

        val targetBufferBytes: Int
        val minBufferMs: Int
        val maxBufferMs: Int
        when {
            isLowRam ||
                (totalRamMb > 0L && totalRamMb <= 2560L) ||
                (totalRamMb <= 0L && memoryClassMb <= 128) -> {
                // Low-RAM / <=2.5GB TV boxes: 36 MiB hard buffer budget
                targetBufferBytes = 36 * 1024 * 1024
                minBufferMs = 10_000
                maxBufferMs = 25_000
            }
            (totalRamMb > 0L && totalRamMb <= 4608L) ||
                (totalRamMb <= 0L && memoryClassMb <= 256) -> {
                // Mid-tier 3–4GB devices: 72 MiB buffer budget
                targetBufferBytes = 72 * 1024 * 1024
                minBufferMs = 15_000
                maxBufferMs = 40_000
            }
            else -> {
                // High-RAM (>=6GB) devices: 128 MiB buffer budget
                targetBufferBytes = 128 * 1024 * 1024
                minBufferMs = 15_000
                maxBufferMs = 60_000
            }
        }

        Log.i(
            TAG,
            "Adaptive LoadControl: lowRam=$isLowRam totalRamMb=$totalRamMb memClassMb=$memoryClassMb " +
                "targetBytes=${targetBufferBytes / (1024 * 1024)}MiB buffer=${minBufferMs}..${maxBufferMs}ms",
        )
        return DefaultLoadControl.Builder()
            .setTargetBufferBytes(targetBufferBytes)
            .setPrioritizeTimeOverSizeThresholds(false)
            .setBufferDurationsMs(
                /* minBufferMs = */ minBufferMs,
                /* maxBufferMs = */ maxBufferMs,
                /* bufferForPlaybackMs = */ 1_500,
                /* bufferForPlaybackAfterRebufferMs = */ 3_000,
            )
            .build()
    }

    private fun openInternal(
        rawUri: String,
        headers: Map<String, String>,
        startPositionMs: Long,
        autoPlay: Boolean,
        externalSubtitles: List<Map<String, Any?>>,
        cacheEnabled: Boolean,
        cacheMaxBytes: Long,
        allowInsecureTls: Boolean = false,
        audioPassthroughModeArg: String? = null,
        selectedExternalSubUri: String? = null,
        initialAudioIndex: Int? = null,
        initialSubtitleIndex: Int? = null,
    ): Boolean {
        val exo = player ?: return false
        if (rawUri.isEmpty()) return false
        try {
            // Stop and detach previous MediaSource loader threads BEFORE releasing/re-acquiring SimpleCache.
            exo.stop()
            exo.clearMediaItems()
            exo.setSeekParameters(SeekParameters.DEFAULT)

            val willUseDiskCache = cacheEnabled && isRemoteHttpUri(rawUri)
            if (holdsCacheRef && (!willUseDiskCache || cacheMaxBytes != currentCacheMaxBytes)) {
                releaseCacheRefIfHeld()
            }

            // Reset per-item telemetry & stale track selector overrides before loading new media.
            droppedFramesTotal = 0
            currentVideoDecoderName = null
            currentAudioDecoderName = null
            latestVideoInputFormat = null
            latestAudioInputFormat = null
            latestBandwidthBitrateBps = null
            latestNetworkSpeedBytesPerSec = null
            telemetryPollTick = 0
            hasEmittedCompleted = false
            hasEmittedChaptersForCurrentMedia = false
            naturalVideoAspectRatio = null
            pendingSelectExternalSubtitleId = null
            pendingInitialAudioIndex = initialAudioIndex?.takeIf { it >= 0 }
            pendingInitialSubtitleIndex = initialSubtitleIndex
            pendingTrackSnapshotSignature = null
            pendingTrackSnapshotStableCount = 0
            currentExternalSubtitles.clear()
            nextExternalSubtitleOrdinal = 1
            windowHdrContentActive = false
            applyWindowColorModeForCurrentContent()
            subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true, clearCueIndex = true)

            if (audioPassthroughModeArg != null) {
                audioPassthroughMode = FiraMedia3PassthroughHelper.normalizeMode(audioPassthroughModeArg)
            }
            if (audioPassthroughMode != sinkBuiltPassthroughMode) {
                rebuildExoPlayerPreservingStateInternal(reloadCurrentMedia = false)
            }
            val activeExo = player ?: return false

            val disableTextInitially = initialSubtitleIndex == -1
            trackSelector?.let { sel ->
                sel.setParameters(
                    sel.buildUponParameters()
                        .clearOverrides()
                        .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, disableTextInitially)
                        .setAudioOffloadPreferences(
                            FiraMedia3PassthroughHelper.buildAudioOffloadPreferences(
                                mode = audioPassthroughMode,
                                hasPcmProcessing = hasActivePcmAudioProcessing(),
                            ),
                        ),
                )
            }

            currentMediaUri = rawUri
            currentHeaders = headers
            currentAllowInsecureTls = allowInsecureTls
            currentCacheEnabled = cacheEnabled
            currentCacheMaxBytes = cacheMaxBytes

            for (sub in externalSubtitles) {
                val subUriRaw = sub["uri"]?.toString()?.trim().orEmpty()
                if (subUriRaw.isEmpty()) continue
                val formatHint = sub["format"]?.toString()
                val mime = guessSubtitleMime(subUriRaw, formatHint) ?: MimeTypes.APPLICATION_SUBRIP
                currentExternalSubtitles.add(
                    ExternalSubtitleSpec(
                        id = "ext_sub_${nextExternalSubtitleOrdinal++}",
                        uri = subUriRaw,
                        title = sub["title"]?.toString()?.takeIf { it.isNotBlank() },
                        language = sub["language"]?.toString()?.takeIf { it.isNotBlank() },
                        mimeType = mime,
                    ),
                )
            }

            var initialSelectedSubId: String? = null
            val desiredSubUri = if (initialSubtitleIndex != -1) {
                selectedExternalSubUri?.trim()?.takeIf { it.isNotEmpty() }
            } else {
                null
            }
            if (desiredSubUri != null) {
                pendingInitialSubtitleIndex = null
                val existing = currentExternalSubtitles.firstOrNull {
                    it.uri.equals(desiredSubUri, ignoreCase = true)
                }
                val targetSpec = existing ?: ExternalSubtitleSpec(
                    id = "ext_sub_${nextExternalSubtitleOrdinal++}",
                    uri = desiredSubUri,
                    title = null,
                    language = null,
                    mimeType = guessSubtitleMime(desiredSubUri, null) ?: MimeTypes.APPLICATION_SUBRIP,
                ).also { currentExternalSubtitles.add(it) }
                initialSelectedSubId = targetSpec.id
                pendingSelectExternalSubtitleId = targetSpec.id
                indexLocalExternalSubtitleCuesAsync(targetSpec.uri)
            }

            val mediaSource = buildCurrentMediaSource(selectedExternalSubId = initialSelectedSubId) ?: return false
            activeExo.setMediaSource(mediaSource, startPositionMs.coerceAtLeast(0L))
            activeExo.playWhenReady = autoPlay
            activeExo.prepare()
            applyVolumeAndBoostInternal()
            launchBackgroundChapterProbe(rawUri, headers, allowInsecureTls)
            return true
        } catch (t: Throwable) {
            Log.e(TAG, "openInternal failed", t)
            emitEvent(mapOf("type" to "error", "message" to (t.message ?: "Media3 open failed")))
            return false
        }
    }

    private fun isRemoteHttpUri(rawUri: String): Boolean {
        val trimmed = rawUri.trim()
        val lower = trimmed.lowercase()
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
            return false
        }
        val host = try {
            Uri.parse(trimmed).host?.trim()?.lowercase().orEmpty()
        } catch (_: Throwable) {
            ""
        }
        // Exclude local loopback Rust proxy (SMB/NFS/WebDAV/Blu-ray concat) from SimpleCache
        // so high-bitrate streams never contend on cache span locks during seek/subtitle reloads.
        if (host.isEmpty() || host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]") {
            return false
        }
        return true
    }

    private fun createHttpDataSourceFactory(headers: Map<String, String>): OkHttpDataSource.Factory {
        return FiraMedia3HttpClientHolder.createDataSourceFactory(
            headers = headers,
            allowInsecureTls = currentAllowInsecureTls,
        )
    }

    private fun createVideoDataSourceFactory(
        rawUri: String,
        headers: Map<String, String>,
        cacheEnabled: Boolean,
        cacheMaxBytes: Long,
    ): DataSource.Factory {
        val httpFactory = createHttpDataSourceFactory(headers)
        val defaultUpstream = DefaultDataSource.Factory(activity, httpFactory)

        if (!cacheEnabled || !isRemoteHttpUri(rawUri)) {
            return defaultUpstream
        }

        val cache = acquireOrReuseSimpleCache(cacheMaxBytes)
        if (cache == null) {
            return defaultUpstream
        }

        return CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(defaultUpstream)
            .setCacheReadDataSourceFactory(FileDataSource.Factory())
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
    }

    private fun acquireOrReuseSimpleCache(maxBytes: Long): SimpleCache? {
        if (holdsCacheRef && activeSimpleCache != null) {
            return activeSimpleCache
        }
        val acquired = FiraMedia3CacheHolder.acquire(activity, maxBytes)
        if (acquired != null) {
            activeSimpleCache = acquired
            holdsCacheRef = true
        }
        return acquired
    }

    private fun releaseCacheRefIfHeld() {
        if (holdsCacheRef) {
            holdsCacheRef = false
            activeSimpleCache = null
            FiraMedia3CacheHolder.releaseRef()
        }
    }

    /**
     * Builds the active Media3 [MediaSource] using `MediaItem.SubtitleConfiguration` via
     * [DefaultMediaSourceFactory] (replacing deprecated `MergingMediaSource` +
     * `SingleSampleMediaSource(C.TIME_UNSET)` so MPEG-TS / Blu-ray / HDR streams never stall
     * or black-screen on subtitle timeline merging).
     */
    private fun buildCurrentMediaSource(selectedExternalSubId: String?): MediaSource? {
        val rawUri = currentMediaUri?.takeIf { it.isNotBlank() } ?: return null
        val mediaUri = toAndroidUri(rawUri)
        val videoDataSourceFactory = createVideoDataSourceFactory(
            rawUri = rawUri,
            headers = currentHeaders,
            cacheEnabled = currentCacheEnabled,
            cacheMaxBytes = currentCacheMaxBytes,
        )

        val subConfigs = currentExternalSubtitles.map { sub ->
            MediaItem.SubtitleConfiguration.Builder(toAndroidUri(sub.uri))
                .setId(sub.id)
                .setMimeType(sub.mimeType)
                .setLabel(sub.title ?: "External")
                .setLanguage(sub.language)
                .setSelectionFlags(
                    if (selectedExternalSubId != null && sub.id == selectedExternalSubId) {
                        C.SELECTION_FLAG_DEFAULT
                    } else {
                        0
                    },
                )
                .build()
        }

        val mediaItem = MediaItem.Builder()
            .setUri(mediaUri)
            .setSubtitleConfigurations(subConfigs)
            .build()

        return DefaultMediaSourceFactory(videoDataSourceFactory)
            .setSubtitleParserFactory(subtitleParserFactory)
            .createMediaSource(mediaItem)
    }

    private fun selectLoadedExternalSubtitleWithoutReload(specId: String): Boolean {
        val exo = player ?: return false
        val selector = trackSelector ?: return false
        val tracks = exo.currentTracks
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_TEXT) continue
            for (i in 0 until group.length) {
                val fmt = group.getTrackFormat(i)
                if (fmt.id == specId) {
                    pendingSelectExternalSubtitleId = null
                    selector.setParameters(
                        selector.buildUponParameters()
                            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                            .addOverride(TrackSelectionOverride(group.mediaTrackGroup, listOf(i))),
                    )
                    return true
                }
            }
        }
        return false
    }

    private fun mountExternalSubtitleInternal(
        subUriRaw: String,
        title: String?,
        language: String?,
        formatHint: String? = null,
    ): Boolean {
        val exo = player ?: return false
        if (currentMediaUri.isNullOrBlank() || subUriRaw.isBlank()) return false
        pendingInitialSubtitleIndex = null
        try {
            val mime = guessSubtitleMime(subUriRaw, formatHint) ?: MimeTypes.APPLICATION_SUBRIP
            val existingIndex = currentExternalSubtitles.indexOfFirst {
                it.uri.equals(subUriRaw, ignoreCase = true)
            }
            if (existingIndex >= 0) {
                val existing = currentExternalSubtitles[existingIndex]
                // Zero-reload path: if this external subtitle is already mounted in ExoPlayer's
                // active track list, switch to it instantly via TrackSelectionOverride!
                if (selectLoadedExternalSubtitleWithoutReload(existing.id)) {
                    subtitleDelayScheduler.clearPendingAndResetHistory(
                        clearView = true,
                        clearCueIndex = true,
                    )
                    indexLocalExternalSubtitleCuesAsync(existing.uri)
                    return true
                }
            }

            val spec = if (existingIndex >= 0) {
                val existing = currentExternalSubtitles[existingIndex]
                val updated = existing.copy(
                    title = title?.takeIf { it.isNotBlank() } ?: existing.title,
                    language = language?.takeIf { it.isNotBlank() } ?: existing.language,
                    mimeType = mime,
                )
                currentExternalSubtitles[existingIndex] = updated
                updated
            } else {
                ExternalSubtitleSpec(
                    id = "ext_sub_${nextExternalSubtitleOrdinal++}",
                    uri = subUriRaw,
                    title = title?.takeIf { it.isNotBlank() },
                    language = language?.takeIf { it.isNotBlank() },
                    mimeType = mime,
                ).also { currentExternalSubtitles.add(it) }
            }

            // Brand-new runtime external subtitle: safely stop decoder, re-assert valid HDR/DV
            // SurfaceView, and restore position/rate/playWhenReady before re-preparing.
            val savedPositionMs = exo.currentPosition.coerceAtLeast(0L)
            val wasPlaying = exo.playWhenReady
            val savedParams = exo.playbackParameters

            val updatedSource = buildCurrentMediaSource(selectedExternalSubId = spec.id) ?: return false
            pendingSelectExternalSubtitleId = spec.id
            hasEmittedCompleted = false
            subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true, clearCueIndex = true)
            indexLocalExternalSubtitleCuesAsync(subUriRaw)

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
            return true
        } catch (t: Throwable) {
            Log.w(TAG, "mountExternalSubtitleInternal failed for $subUriRaw", t)
            return false
        }
    }

    private fun toAndroidUri(raw: String): Uri {
        val trimmed = raw.trim()
        return if (trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true) ||
            trimmed.startsWith("content://", ignoreCase = true) ||
            trimmed.startsWith("file://", ignoreCase = true)
        ) {
            Uri.parse(trimmed)
        } else {
            Uri.fromFile(File(trimmed))
        }
    }

    private fun guessSubtitleMime(uri: String, formatHint: String? = null): String? {
        val hint = formatHint?.trim()?.lowercase()?.removePrefix(".").orEmpty()
        when (hint) {
            "srt", "subrip" -> return MimeTypes.APPLICATION_SUBRIP
            "vtt", "webvtt" -> return MimeTypes.TEXT_VTT
            "ttml", "xml", "dfxp" -> return MimeTypes.APPLICATION_TTML
            "ass", "ssa" -> return MimeTypes.TEXT_SSA
        }
        val lower = uri.substringBefore('?').substringBefore('#').lowercase()
        return when {
            lower.endsWith(".srt") -> MimeTypes.APPLICATION_SUBRIP
            lower.endsWith(".vtt") -> MimeTypes.TEXT_VTT
            lower.endsWith(".ttml") || lower.endsWith(".xml") -> MimeTypes.APPLICATION_TTML
            lower.endsWith(".ass") || lower.endsWith(".ssa") -> MimeTypes.TEXT_SSA
            else -> null
        }
    }

    private fun indexLocalExternalSubtitleCuesAsync(subUriRaw: String) {
        val trimmed = subUriRaw.trim()
        if (trimmed.isEmpty()) return
        val lower = trimmed.substringBefore('?').substringBefore('#').lowercase()
        if (!lower.endsWith(".srt") && !lower.endsWith(".vtt")) return
        val localFile = when {
            trimmed.startsWith("file://", ignoreCase = true) -> {
                Uri.parse(trimmed).path?.let { File(it) }
            }
            !trimmed.contains("://") -> File(trimmed)
            else -> null
        } ?: return
        try {
            getOrCreateChapterProbeExecutor().execute {
                try {
                    if (localFile.isFile && localFile.canRead()) {
                        subtitleDelayScheduler.loadExternalSubtitleCues(localFile, replaceExisting = true)
                    }
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
        }
    }

    private fun hasActivePcmAudioProcessing(): Boolean =
        audioDelayProcessor.hasNonZeroDelay() ||
            FiraMedia3ChannelModeHelper.requiresPcmChannelMixing(audioChannelMode) ||
            nightModeDrcEnabled ||
            voiceBoostEnabled ||
            requestedVolumeGain > 1.001f

    private fun applyAudioOffloadPreferencesInternal() {
        val selector = trackSelector ?: return
        selector.setParameters(
            selector.buildUponParameters()
                .setAudioOffloadPreferences(
                    FiraMedia3PassthroughHelper.buildAudioOffloadPreferences(
                        mode = audioPassthroughMode,
                        hasPcmProcessing = hasActivePcmAudioProcessing(),
                    ),
                ),
        )
    }

    private fun resolveActiveAudioChannelCount(): Int {
        val processorOut = channelMixingProcessor.getConfiguredOutputChannels()
        if (processorOut in 1..8) return processorOut
        val exoCh = player?.audioFormat?.channelCount
        if (exoCh != null && exoCh in 1..8) return exoCh
        val latestCh = latestAudioInputFormat?.channelCount
        if (latestCh != null && latestCh in 1..8) return latestCh
        return 2
    }

    private fun applyVolumeAndBoostInternal() {
        val exo = player ?: return
        val gain = requestedVolumeGain.coerceIn(0f, 2f)
        exo.volume = gain.coerceIn(0f, 1f)
        audioEffects.update(
            audioSessionId = exo.audioSessionId,
            volumeGain = gain,
            nightModeDrc = nightModeDrcEnabled,
            voiceBoost = voiceBoostEnabled,
            channelCount = resolveActiveAudioChannelCount(),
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
            if (wasNegative) {
                player?.seekTo(currentPosMs)
            }
        } else {
            subtitleDelayScheduler.setPositiveDelayMs(0L, currentPosMs)
            subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true)
            subtitleParserFactory.negativeOffsetUs = clamped.toLong() * 1_000L
            if (clamped != previous) {
                // Re-sync text renderer so Media3 re-parses subtitle chunks with shifted timestamps.
                player?.seekTo(currentPosMs)
            }
        }
    }

    private fun stepFrameInternal(forward: Boolean) {
        val exo = player ?: return
        exo.pause()
        val fps = exo.videoFormat?.frameRate?.takeIf { it.isFinite() && it > 1f && it <= 240f }
            ?: latestVideoInputFormat?.frameRate?.takeIf { it.isFinite() && it > 1f && it <= 240f }
            ?: 24f
        val frameDurationMs = (1000.0 / fps.toDouble()).roundToLong().coerceIn(8L, 100L)
        val currentMs = exo.currentPosition.coerceAtLeast(0L)
        val durationMs = exo.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: Long.MAX_VALUE
        val targetMs = if (forward) {
            (currentMs + frameDurationMs).coerceAtMost(durationMs)
        } else {
            (currentMs - frameDurationMs).coerceAtLeast(0L)
        }
        hasEmittedCompleted = false
        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = false)
        exo.setSeekParameters(SeekParameters.EXACT)
        exo.seekTo(targetMs)
        emitEvent(
            mapOf(
                "type" to "position",
                "positionMs" to targetMs,
                "bufferedMs" to exo.bufferedPosition.coerceAtLeast(targetMs),
                "durationMs" to exo.duration.takeIf { it != C.TIME_UNSET && it > 0L },
            ),
        )
    }

    private fun launchBackgroundChapterProbe(
        rawUri: String,
        headers: Map<String, String>,
        allowInsecureTls: Boolean,
    ) {
        val gen = ++chapterProbeGeneration
        try {
            getOrCreateChapterProbeExecutor().execute {
                val probed = FiraMedia3ChapterExtractor.probeMatroskaChapters(
                    rawUri = rawUri,
                    headers = headers,
                    allowInsecureTls = allowInsecureTls,
                )
                if (probed.isEmpty()) return@execute
                mainHandler.post {
                    if (!isInitialized || gen != chapterProbeGeneration || hasEmittedChaptersForCurrentMedia) {
                        return@post
                    }
                    emitChaptersSnapshot(probed)
                }
            }
        } catch (_: Throwable) {
        }
    }

    private fun emitChaptersSnapshot(chapters: List<FiraMedia3ChapterExtractor.ChapterItem>) {
        if (chapters.isEmpty()) return
        hasEmittedChaptersForCurrentMedia = true
        emitEvent(
            mapOf(
                "type" to "chapters",
                "chapters" to chapters.map { it.toEventMap() },
            ),
        )
    }

    private fun applyBoxFitInternal(mode: Int) {
        val arfl = aspectContainer ?: return
        when (mode) {
            1 -> {
                aspectRatioOverride = null
                arfl.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                naturalVideoAspectRatio?.let { arfl.setAspectRatio(it) }
            }
            2 -> {
                aspectRatioOverride = null
                arfl.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FILL
            }
            else -> {
                arfl.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                (aspectRatioOverride ?: naturalVideoAspectRatio)?.let { arfl.setAspectRatio(it) }
            }
        }
        applyVideoGeometryInternal()
    }

    private fun applyVideoGeometryInternal() {
        val arfl = aspectContainer ?: return
        val safeZoom = videoZoomScale.coerceIn(0.5f, 3.0f)
        arfl.scaleX = if (videoMirrorHorizontal) -safeZoom else safeZoom
        arfl.scaleY = if (videoMirrorVertical) -safeZoom else safeZoom
        val maxPanFraction = ((safeZoom - 1f) / 2f).coerceAtLeast(0f)
        val clampedX = if (videoPanX.isFinite()) videoPanX.coerceIn(-maxPanFraction, maxPanFraction) else 0f
        val clampedY = if (videoPanY.isFinite()) videoPanY.coerceIn(-maxPanFraction, maxPanFraction) else 0f
        arfl.translationX = arfl.width * clampedX
        arfl.translationY = arfl.height * clampedY
    }

    private fun buildCapabilitiesMap(): Map<String, Boolean> = mapOf(
        "supportsMirror" to true,
        "supportsPan" to true,
        "supportsZoom" to true,
        "supportsRotate180" to true,
        "supportsRotate90Or270" to false,
        "supportsVideoEq" to false,
        "supportsSharpen" to false,
        "supportsCropPreset" to false,
        "supportsScreenshot" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N),
    )

    private fun captureScreenshotInternal(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            result.error("UNSUPPORTED_API", "PixelCopy requires Android 7.0 (API 24)+", null)
            return
        }
        val sv = surfaceView
        val holderSurface = sv?.holder?.surface
        if (sv == null || holderSurface == null || !holderSurface.isValid || surfaceDetached) {
            result.error("SURFACE_NOT_READY", "Video surface is not ready for screenshot capture", null)
            return
        }
        if (latestVideoInputFormat?.drmInitData != null) {
            result.error("DRM_PROTECTED", "Cannot capture screenshots of DRM-protected video", null)
            return
        }

        val videoSize = player?.videoSize
        var width = sv.width.takeIf { it > 0 } ?: (videoSize?.width ?: 0)
        var height = sv.height.takeIf { it > 0 } ?: (videoSize?.height ?: 0)
        if (width <= 0 || height <= 0) {
            result.error("SURFACE_NOT_READY", "Video surface has zero dimensions", null)
            return
        }
        val maxDim = 3840
        if (width > maxDim || height > maxDim) {
            val factor = maxDim.toFloat() / maxOf(width, height).toFloat()
            width = (width * factor).roundToInt().coerceAtLeast(1)
            height = (height * factor).roundToInt().coerceAtLeast(1)
        }

        val bitmap = try {
            Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        } catch (t: Throwable) {
            result.error("OUT_OF_MEMORY", t.message ?: "Failed to allocate screenshot bitmap", null)
            return
        }

        val replied = AtomicBoolean(false)
        fun replySuccess(bytes: ByteArray) {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post { result.success(bytes) }
            }
        }
        fun replyError(code: String, message: String) {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post { result.error(code, message, null) }
            }
        }

        try {
            PixelCopy.request(
                sv,
                bitmap,
                { copyResult ->
                    if (copyResult == PixelCopy.SUCCESS) {
                        try {
                            getOrCreateScreenshotExecutor().execute {
                                try {
                                    val baos = ByteArrayOutputStream()
                                    val compressed = bitmap.compress(Bitmap.CompressFormat.PNG, 100, baos)
                                    if (compressed) {
                                        replySuccess(baos.toByteArray())
                                    } else {
                                        replyError("PNG_ENCODE_FAILED", "Failed to encode screenshot PNG")
                                    }
                                } catch (t: Throwable) {
                                    replyError("PNG_ENCODE_FAILED", t.message ?: "PNG encoding error")
                                } finally {
                                    if (!bitmap.isRecycled) {
                                        bitmap.recycle()
                                    }
                                }
                            }
                        } catch (t: Throwable) {
                            if (!bitmap.isRecycled) {
                                bitmap.recycle()
                            }
                            replyError("PNG_ENCODE_FAILED", t.message ?: "Screenshot executor unavailable")
                        }
                    } else {
                        if (!bitmap.isRecycled) {
                            bitmap.recycle()
                        }
                        when (copyResult) {
                            PixelCopy.ERROR_SOURCE_NO_DATA ->
                                replyError("SURFACE_NOT_READY", "No video frame available yet")
                            PixelCopy.ERROR_SOURCE_INVALID ->
                                replyError("DRM_OR_INVALID_SURFACE", "Video surface cannot be captured (possibly DRM protected)")
                            else ->
                                replyError("PIXEL_COPY_FAILED", "PixelCopy failed with code $copyResult")
                        }
                    }
                },
                mainHandler,
            )
        } catch (e: SecurityException) {
            if (!bitmap.isRecycled) bitmap.recycle()
            replyError("DRM_PROTECTED", e.message ?: "Surface is protected by DRM")
        } catch (e: IllegalArgumentException) {
            if (!bitmap.isRecycled) bitmap.recycle()
            replyError("SURFACE_NOT_READY", e.message ?: "Video surface is not attached or ready")
        } catch (t: Throwable) {
            if (!bitmap.isRecycled) bitmap.recycle()
            replyError("PIXEL_COPY_ERROR", t.message ?: "Screenshot capture failed")
        }
    }

    private fun applyAspectRatioInternal(preset: String, explicitRatio: Float?) {
        val arfl = aspectContainer ?: return
        when (preset) {
            "fill", "stretch" -> {
                aspectRatioOverride = null
                arfl.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FILL
                return
            }
            "zoom", "cover" -> {
                aspectRatioOverride = null
                arfl.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                naturalVideoAspectRatio?.let { arfl.setAspectRatio(it) }
                return
            }
            "auto", "fit", "" -> {
                if (explicitRatio == null || !explicitRatio.isFinite() || explicitRatio <= 0f) {
                    aspectRatioOverride = null
                    arfl.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                    naturalVideoAspectRatio?.let { arfl.setAspectRatio(it) }
                    return
                }
            }
        }

        val resolvedRatio = when (preset) {
            "16:9", "r16x9" -> 16f / 9f
            "4:3", "r4x3" -> 4f / 3f
            "21:9", "r21x9" -> 21f / 9f
            "2.35:1", "r235x1" -> 2.35f
            "2.39:1" -> 2.39f
            "1:1" -> 1f
            else -> explicitRatio ?: parseAspectRatioString(preset)
        }

        if (resolvedRatio != null && resolvedRatio.isFinite() && resolvedRatio in 0.25f..6.0f) {
            aspectRatioOverride = resolvedRatio
            arfl.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            arfl.setAspectRatio(resolvedRatio)
        } else {
            aspectRatioOverride = null
            arfl.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            naturalVideoAspectRatio?.let { arfl.setAspectRatio(it) }
        }
    }

    private fun parseAspectRatioString(raw: String): Float? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        val colonParts = trimmed.split(':')
        if (colonParts.size == 2) {
            val w = colonParts[0].toFloatOrNull()
            val h = colonParts[1].toFloatOrNull()
            if (w != null && h != null && w > 0f && h > 0f) {
                return w / h
            }
        }
        return trimmed.toFloatOrNull()?.takeIf { it.isFinite() && it > 0f }
    }

    private fun selectAudioTrackInternal(id: String) {
        val selector = trackSelector ?: return
        pendingInitialAudioIndex = null
        val builder = selector.buildUponParameters()
        if (id == "no") {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true)
        } else if (id == "auto" || id.isEmpty()) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
        } else {
            val target = audioTrackMap[id] ?: return
            builder.setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                .addOverride(TrackSelectionOverride(target.first.mediaTrackGroup, listOf(target.second)))
        }
        selector.setParameters(builder)
    }

    private fun selectSubtitleTrackInternal(id: String) {
        val selector = trackSelector ?: return
        pendingSelectExternalSubtitleId = null
        pendingInitialSubtitleIndex = null
        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = true, clearCueIndex = true)
        val builder = selector.buildUponParameters()
        if (id == "no") {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
        } else if (id == "auto" || id.isEmpty()) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                .clearOverridesOfType(C.TRACK_TYPE_TEXT)
        } else {
            val target = subtitleTrackMap[id] ?: return
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                .addOverride(TrackSelectionOverride(target.first.mediaTrackGroup, listOf(target.second)))
        }
        selector.setParameters(builder)
    }

    private fun applySubtitleStyleInternal(spec: SubtitleStyleSpec) {
        val sv = subtitleView ?: return
        val typefaceStyle = if (spec.bold) Typeface.BOLD else Typeface.NORMAL
        val typeface = if (spec.fontFamily.isNotBlank()) {
            try {
                Typeface.create(spec.fontFamily, typefaceStyle)
            } catch (_: Throwable) {
                if (spec.bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            }
        } else {
            if (spec.bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        }

        val style = CaptionStyleCompat(
            spec.foregroundColor,
            spec.backgroundColor,
            spec.windowColor,
            spec.edgeType,
            spec.edgeColor,
            typeface,
        )
        sv.setApplyEmbeddedStyles(spec.applyEmbeddedStyles && spec.hdrBrightness >= 0.99f)
        sv.setApplyEmbeddedFontSizes(spec.applyEmbeddedStyles)
        sv.setStyle(style)
        sv.setFixedTextSize(TypedValue.COMPLEX_UNIT_SP, spec.fontSizeSp)
        sv.setBottomPaddingFraction(spec.bottomPaddingFraction)
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState != Player.STATE_ENDED) {
                hasEmittedCompleted = false
            }
            emitPlaybackState()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            emitPlaybackState()
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            emitPlaybackState()
        }

        override fun onAudioSessionIdChanged(audioSessionId: Int) {
            applyVolumeAndBoostInternal()
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width <= 0 || videoSize.height <= 0) return
            val aspect = (videoSize.width * videoSize.pixelWidthHeightRatio) / videoSize.height.toFloat()
            if (aspect.isFinite() && aspect > 0f) {
                naturalVideoAspectRatio = aspect
                aspectContainer?.setAspectRatio(aspectRatioOverride ?: aspect)
            }
            val fps = player?.videoFormat?.frameRate?.takeIf { it > 0f }?.toDouble()
            updateWindowColorModeForCurrentVideo()
            emitEvent(
                mapOf(
                    "type" to "videoSize",
                    "width" to videoSize.width,
                    "height" to videoSize.height,
                    "fps" to fps,
                ),
            )
            emitTelemetrySnapshot()
        }

        override fun onTracksChanged(tracks: Tracks) {
            applyPendingInitialTrackSelection(tracks)
            applyPendingExternalSubtitleSelection(tracks)
            emitTracksSnapshot(tracks)
            emitTelemetrySnapshot()
        }

        override fun onCues(cueGroup: CueGroup) {
            val posMs = player?.currentPosition?.coerceAtLeast(0L) ?: 0L
            subtitleDelayScheduler.onIncomingCues(cueGroup.cues, posMs)
        }

        override fun onMetadata(metadata: Metadata) {
            if (hasEmittedChaptersForCurrentMedia) return
            val id3Chapters = FiraMedia3ChapterExtractor.extractFromMetadata(metadata)
            if (id3Chapters.isNotEmpty()) {
                emitChaptersSnapshot(id3Chapters)
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            Log.w(TAG, "Media3 PlaybackException (${error.errorCodeName}): ${error.message}")
            audioEffects.release()
            emitEvent(
                mapOf(
                    "type" to "error",
                    "code" to error.errorCodeName,
                    "message" to "${error.errorCodeName}: ${error.message ?: "decoder error"}",
                ),
            )
        }
    }

    private fun applyPendingInitialTrackSelection(tracks: Tracks) {
        val selector = trackSelector ?: return
        val desiredAudioIdx = pendingInitialAudioIndex
        val desiredSubIdx = pendingInitialSubtitleIndex
        if (desiredAudioIdx == null && desiredSubIdx == null) return

        val snapshotSignature = buildString {
            for (group in tracks.groups) {
                append(group.type).append(':').append(group.length).append('|')
                for (i in 0 until group.length) {
                    val format = group.getTrackFormat(i)
                    append(format.id ?: "")
                        .append(':')
                        .append(format.sampleMimeType ?: "")
                        .append(':')
                        .append(format.language ?: "")
                        .append(';')
                }
            }
        }
        if (snapshotSignature == pendingTrackSnapshotSignature) {
            pendingTrackSnapshotStableCount++
        } else {
            pendingTrackSnapshotSignature = snapshotSignature
            pendingTrackSnapshotStableCount = 1
        }
        val snapshotStable = pendingTrackSnapshotStableCount >= 2

        var builder: DefaultTrackSelector.Parameters.Builder? = null
        fun ensureBuilder(): DefaultTrackSelector.Parameters.Builder {
            return builder ?: selector.buildUponParameters().also { builder = it }
        }

        if (desiredAudioIdx != null) {
            val audioTracks = ArrayList<Pair<Tracks.Group, Int>>()
            for (group in tracks.groups) {
                if (group.type != C.TRACK_TYPE_AUDIO) continue
                for (i in 0 until group.length) {
                    audioTracks.add(group to i)
                }
            }
            if (audioTracks.isNotEmpty()) {
                if (desiredAudioIdx in audioTracks.indices) {
                    pendingInitialAudioIndex = null
                    val (group, trackIndex) = audioTracks[desiredAudioIdx]
                    if (!group.isTrackSelected(trackIndex)) {
                        ensureBuilder()
                            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                            .addOverride(TrackSelectionOverride(group.mediaTrackGroup, listOf(trackIndex)))
                    }
                } else if (snapshotStable) {
                    // A stable snapshot with a complete audio list proves that
                    // the persisted index is unavailable for this media. Do
                    // not keep retrying it forever on every Tracks callback.
                    pendingInitialAudioIndex = null
                }
            } else if (snapshotStable) {
                pendingInitialAudioIndex = null
            }
        }

        if (desiredSubIdx != null) {
            if (desiredSubIdx == -1) {
                if (tracks.groups.isNotEmpty()) {
                    pendingInitialSubtitleIndex = null
                    pendingSelectExternalSubtitleId = null
                    ensureBuilder()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                        .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                }
            } else {
                val textTracks = ArrayList<Pair<Tracks.Group, Int>>()
                for (group in tracks.groups) {
                    if (group.type != C.TRACK_TYPE_TEXT) continue
                    for (i in 0 until group.length) {
                        textTracks.add(group to i)
                    }
                }
                if (textTracks.isNotEmpty()) {
                    if (desiredSubIdx in textTracks.indices) {
                        pendingInitialSubtitleIndex = null
                        val (group, trackIndex) = textTracks[desiredSubIdx]
                        if (!group.isTrackSelected(trackIndex)) {
                            ensureBuilder()
                                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                                .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                                .addOverride(TrackSelectionOverride(group.mediaTrackGroup, listOf(trackIndex)))
                        }
                    } else if (snapshotStable) {
                        pendingInitialSubtitleIndex = null
                    }
                } else if (snapshotStable) {
                    pendingInitialSubtitleIndex = null
                }
            }
        }

        builder?.let { selector.setParameters(it) }
    }

    private fun applyPendingExternalSubtitleSelection(tracks: Tracks) {
        val pendingId = pendingSelectExternalSubtitleId ?: return
        val selector = trackSelector ?: return
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_TEXT) continue
            for (i in 0 until group.length) {
                val fmt = group.getTrackFormat(i)
                if (fmt.id == pendingId) {
                    pendingSelectExternalSubtitleId = null
                    if (!group.isTrackSelected(i)) {
                        selector.setParameters(
                            selector.buildUponParameters()
                                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                                .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                                .addOverride(TrackSelectionOverride(group.mediaTrackGroup, listOf(i))),
                        )
                    }
                    return
                }
            }
        }
    }

    private val analyticsListener = object : AnalyticsListener {
        override fun onVideoDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) {
            currentVideoDecoderName = decoderName
            Log.i(TAG, "Media3 video decoder active: $decoderName")
            emitTelemetrySnapshot()
        }

        override fun onAudioDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) {
            currentAudioDecoderName = decoderName
            emitTelemetrySnapshot()
        }

        override fun onVideoInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            latestVideoInputFormat = format
            updateWindowColorModeForCurrentVideo()
            emitTelemetrySnapshot()
        }

        override fun onAudioInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            latestAudioInputFormat = format
            applyVolumeAndBoostInternal()
            emitTelemetrySnapshot()
        }

        override fun onBandwidthEstimate(
            eventTime: AnalyticsListener.EventTime,
            totalLoadTimeMs: Int,
            totalBytesLoaded: Long,
            bitrateEstimate: Long,
        ) {
            if (bitrateEstimate > 0L) {
                latestBandwidthBitrateBps = bitrateEstimate.toDouble()
            }
            if (totalLoadTimeMs > 0 && totalBytesLoaded > 0L) {
                latestNetworkSpeedBytesPerSec =
                    (totalBytesLoaded.toDouble() * 1000.0) / totalLoadTimeMs.toDouble()
            } else if (bitrateEstimate > 0L) {
                latestNetworkSpeedBytesPerSec = bitrateEstimate.toDouble() / 8.0
            }
        }

        override fun onLoadCompleted(
            eventTime: AnalyticsListener.EventTime,
            loadEventInfo: LoadEventInfo,
            mediaLoadData: MediaLoadData,
        ) {
            if (loadEventInfo.bytesLoaded > 0L && loadEventInfo.loadDurationMs > 0L) {
                latestNetworkSpeedBytesPerSec =
                    (loadEventInfo.bytesLoaded.toDouble() * 1000.0) /
                        loadEventInfo.loadDurationMs.toDouble()
            }
        }

        override fun onDroppedVideoFrames(
            eventTime: AnalyticsListener.EventTime,
            droppedFrames: Int,
            elapsedMs: Long,
        ) {
            droppedFramesTotal += droppedFrames
        }
    }

    private fun emitPlaybackState() {
        val exo = player ?: return
        val isEnded = exo.playbackState == Player.STATE_ENDED
        val emitCompletedNow = isEnded && !hasEmittedCompleted
        if (emitCompletedNow) {
            hasEmittedCompleted = true
        }
        emitEvent(
            mapOf(
                "type" to "state",
                "playing" to exo.isPlaying,
                "playWhenReady" to exo.playWhenReady,
                "buffering" to (exo.playbackState == Player.STATE_BUFFERING),
                "completed" to emitCompletedNow,
            ),
        )
    }

    private fun emitTracksSnapshot(tracks: Tracks) {
        audioTrackMap.clear()
        subtitleTrackMap.clear()
        val videoList = ArrayList<Map<String, Any?>>()
        val audioList = ArrayList<Map<String, Any?>>()
        val subList = ArrayList<Map<String, Any?>>()

        var audioOrdinal = 1
        var subOrdinal = 1

        for (group in tracks.groups) {
            for (i in 0 until group.length) {
                val fmt = group.getTrackFormat(i)
                val selected = group.isTrackSelected(i)
                when (group.type) {
                    C.TRACK_TYPE_VIDEO -> {
                        videoList.add(
                            mapOf(
                                "id" to (fmt.id ?: "v_${videoList.size + 1}"),
                                "title" to fmt.label,
                                "language" to fmt.language,
                                "codec" to (fmt.codecs ?: fmt.sampleMimeType),
                                "width" to fmt.width.takeIf { it > 0 },
                                "height" to fmt.height.takeIf { it > 0 },
                                "fps" to fmt.frameRate.takeIf { it > 0f }?.toDouble(),
                                "selected" to selected,
                            ),
                        )
                    }
                    C.TRACK_TYPE_AUDIO -> {
                        val id = "a_${audioOrdinal++}"
                        audioTrackMap[id] = group to i
                        audioList.add(
                            mapOf(
                                "id" to id,
                                "title" to (fmt.label ?: fmt.language ?: "Audio ${audioOrdinal - 1}"),
                                "language" to fmt.language,
                                "codec" to (fmt.codecs ?: fmt.sampleMimeType),
                                "channels" to fmt.channelCount.takeIf { it > 0 },
                                "selected" to selected,
                            ),
                        )
                    }
                    C.TRACK_TYPE_TEXT -> {
                        val id = "s_${subOrdinal++}"
                        subtitleTrackMap[id] = group to i
                        val externalSub = fmt.id?.let { fmtId ->
                            currentExternalSubtitles.firstOrNull { it.id == fmtId }
                        }
                        subList.add(
                            mapOf(
                                "id" to id,
                                "title" to (fmt.label ?: fmt.language ?: "Subtitle ${subOrdinal - 1}"),
                                "language" to fmt.language,
                                "codec" to (fmt.codecs ?: fmt.sampleMimeType),
                                "selected" to selected,
                                "externalUri" to externalSub?.uri,
                            ),
                        )
                    }
                }
            }
        }

        emitEvent(
            mapOf(
                "type" to "tracks",
                "video" to videoList,
                "audio" to audioList,
                "subtitle" to subList,
            ),
        )
    }

    private fun emitTelemetrySnapshot() {
        val exo = player ?: return
        val vf = exo.videoFormat ?: latestVideoInputFormat
        val af = exo.audioFormat ?: latestAudioInputFormat
        val colorInfo = vf?.colorInfo
        val mime = vf?.sampleMimeType?.lowercase().orEmpty()
        val codecs = vf?.codecs?.lowercase().orEmpty()
        val decoderIndicatesDv = currentVideoDecoderName?.let { DV_DECODER_TOKEN_RE.containsMatchIn(it) } == true
        val isDv = mime == MimeTypes.VIDEO_DOLBY_VISION ||
            codecs.startsWith("dvh1") ||
            codecs.startsWith("dvhe") ||
            codecs.startsWith("dav1") ||
            codecs.startsWith("dvav") ||
            decoderIndicatesDv
        val dvProfile = parseDolbyVisionProfile(codecs)
        val transfer = when (colorInfo?.colorTransfer) {
            C.COLOR_TRANSFER_ST2084 -> "pq"
            C.COLOR_TRANSFER_HLG -> "hlg"
            else -> if (isDv) "pq" else "bt.1886"
        }
        val primaries = when (colorInfo?.colorSpace) {
            C.COLOR_SPACE_BT2020 -> "bt.2020"
            C.COLOR_SPACE_BT709 -> "bt.709"
            else -> if (isDv) "bt.2020" else "bt.709"
        }
        val isHdr = isDv || ColorInfo.isTransferHdr(colorInfo)

        val meterBitrate = bandwidthMeter?.bitrateEstimate?.takeIf { it > 0L }?.toDouble()
        val liveBitrateBps = vf?.bitrate?.takeIf { it > 0 }?.toDouble()
            ?: latestVideoInputFormat?.bitrate?.takeIf { it > 0 }?.toDouble()
            ?: latestBandwidthBitrateBps
            ?: meterBitrate
        val cacheSpeedBytesPerSec = latestNetworkSpeedBytesPerSec
            ?: meterBitrate?.div(8.0)
            ?: latestBandwidthBitrateBps?.div(8.0)
        val bufferedAheadSec =
            ((exo.bufferedPosition - exo.currentPosition).coerceAtLeast(0L)).toDouble() / 1000.0

        emitEvent(
            mapOf(
                "type" to "telemetry",
                "decoderName" to (currentVideoDecoderName ?: "MediaCodec HW"),
                "videoCodec" to (vf?.codecs ?: vf?.sampleMimeType),
                "videoCodecDesc" to vf?.sampleMimeType,
                "audioCodec" to (af?.sampleMimeType ?: currentAudioDecoderName),
                "audioCodecDesc" to (af?.codecs ?: af?.sampleMimeType),
                "audioChannels" to af?.channelCount?.takeIf { it > 0 },
                "width" to vf?.width?.takeIf { it > 0 },
                "height" to vf?.height?.takeIf { it > 0 },
                "fps" to vf?.frameRate?.takeIf { it > 0f }?.toDouble(),
                "droppedFrames" to droppedFramesTotal,
                "videoBitrateBps" to liveBitrateBps,
                "cacheSpeedBps" to cacheSpeedBytesPerSec,
                "cacheDurationSec" to bufferedAheadSec,
                "isDolbyVision" to isDv,
                "dolbyVisionProfile" to dvProfile,
                "isHdr" to isHdr,
                // Media3 has no runtime color-validation signal here. Report
                // native HDR only for non-DV HDR whose transfer type matches
                // the display's reported HDR capabilities, keeping DV unverified.
                "isNativeHdrOutput" to (isHdr && !isDv && displaySupportsHdr(colorInfo?.colorTransfer)),
                "transfer" to transfer,
                "primaries" to primaries,
                "colorMatrix" to if (isDv) "dolbyvision" else primaries,
            ),
        )
    }

    private fun displaySupportsHdr(colorTransfer: Int?): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        val expectedTypes = when (colorTransfer) {
            C.COLOR_TRANSFER_ST2084 -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                intArrayOf(
                    Display.HdrCapabilities.HDR_TYPE_HDR10,
                    Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS,
                )
            } else {
                intArrayOf(Display.HdrCapabilities.HDR_TYPE_HDR10)
            }
            C.COLOR_TRANSFER_HLG -> intArrayOf(
                Display.HdrCapabilities.HDR_TYPE_HLG,
            )
            else -> return false
        }
        return try {
            val dm = activity.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
            val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                try {
                    activity.display
                } catch (_: Throwable) {
                    null
                } ?: dm?.getDisplay(Display.DEFAULT_DISPLAY)
            } else {
                dm?.getDisplay(Display.DEFAULT_DISPLAY)
                    ?: run {
                        @Suppress("DEPRECATION")
                        activity.windowManager?.defaultDisplay
                    }
            } ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val modeTypes = display.mode?.supportedHdrTypes
                if (modeTypes != null && modeTypes.any { it in expectedTypes }) {
                    return true
                }
            }
            @Suppress("DEPRECATION")
            val capTypes = display.hdrCapabilities?.supportedHdrTypes
            capTypes != null && capTypes.any { it in expectedTypes }
        } catch (_: Throwable) {
            false
        }
    }

    private fun parseDolbyVisionProfile(codecs: String): Int? {
        // RFC 6381 Dolby Vision strings look like "dvh1.05.06", "dvhe.08.06", "dav1.10.06".
        val parts = codecs.split('.')
        if (parts.size >= 2 && (parts[0] == "dvh1" || parts[0] == "dvhe" || parts[0] == "dav1" || parts[0] == "dvav")) {
            return parts[1].toIntOrNull()
        }
        return null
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
        isInitialized = false
        chapterProbeGeneration++
        shutdownBackgroundExecutors()
        mainHandler.removeCallbacks(positionPoller)
        subtitleDelayScheduler.clearPendingAndResetHistory(clearView = false)
        subtitleParserFactory.negativeOffsetUs = 0L
        subtitleDelayMs = 0
        audioTrackMap.clear()
        subtitleTrackMap.clear()
        currentExternalSubtitles.clear()
        currentMediaUri = null
        currentHeaders = emptyMap()
        currentAllowInsecureTls = false
        pendingSelectExternalSubtitleId = null
        pendingInitialAudioIndex = null
        pendingInitialSubtitleIndex = null
        pendingTrackSnapshotSignature = null
        pendingTrackSnapshotStableCount = 0
        hasEmittedCompleted = false
        hasEmittedChaptersForCurrentMedia = false
        naturalVideoAspectRatio = null
        aspectRatioOverride = null
        videoZoomScale = 1.0f
        videoMirrorHorizontal = false
        videoMirrorVertical = false
        videoPanX = 0f
        videoPanY = 0f
        aspectLayoutListener?.let { listener ->
            try {
                aspectContainer?.removeOnLayoutChangeListener(listener)
            } catch (_: Throwable) {
            }
        }
        aspectLayoutListener = null
        latestVideoInputFormat = null
        latestAudioInputFormat = null
        latestBandwidthBitrateBps = null
        latestNetworkSpeedBytesPerSec = null
        bandwidthMeter = null
        windowHdrContentActive = false

        audioEffects.release()

        val exo = player
        player = null
        if (exo != null) {
            try {
                exo.removeListener(playerListener)
                exo.removeAnalyticsListener(analyticsListener)
                exo.clearVideoSurfaceView(surfaceView)
                exo.stop()
                exo.release()
            } catch (_: Throwable) {
            }
        }
        trackSelector = null
        releaseCacheRefIfHeld()

        val cb = surfaceHolderCallback
        surfaceHolderCallback = null
        if (cb != null) {
            try {
                surfaceView?.holder?.removeCallback(cb)
            } catch (_: Throwable) {
            }
        }
        surfaceDetached = false
        activityPaused = false

        val container = surfaceContainer
        surfaceContainer = null
        aspectContainer = null
        surfaceView = null
        subtitleView = null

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
}
