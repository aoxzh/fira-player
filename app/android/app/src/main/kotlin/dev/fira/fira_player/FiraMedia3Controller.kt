package dev.fira.fira_player

import android.app.Activity
import android.content.pm.ActivityInfo
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DecoderCounters
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Native Android Media3 / ExoPlayer backend rendered onto a hardware SurfaceView
 * beneath Flutter's transparent UI layer.
 *
 * Directly invokes the device's native `video/dolby-vision` (`c2.qti.dv.decoder`, etc.)
 * and 10-bit HDR10/HLG MediaCodec pipelines + sets `Window.colorMode = COLOR_MODE_HDR`
 * so flagship HDR OLED displays (e.g. vivo X200 Ultra / Android 17) output true native
 * Dolby Vision & 10-bit HDR peak luminance without IPTPQc2 purple tint.
 */
@OptIn(UnstableApi::class)
class FiraMedia3Controller(
    private val activity: Activity,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val TAG = "FiraMedia3Controller"
        const val METHOD_CHANNEL = "dev.fira.player/media3"
        const val EVENT_CHANNEL = "dev.fira.player/media3_events"
        private const val POSITION_POLL_MS = 250L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private var player: ExoPlayer? = null
    private var trackSelector: DefaultTrackSelector? = null
    private var surfaceContainer: FrameLayout? = null
    private var aspectContainer: AspectRatioFrameLayout? = null
    private var surfaceView: SurfaceView? = null
    private var subtitleView: SubtitleView? = null

    private var currentVideoDecoderName: String? = null
    private var currentAudioDecoderName: String? = null
    private var droppedFramesTotal: Int = 0
    private var isInitialized: Boolean = false
    private var previousColorMode: Int? = null

    // Track ID -> (TrackGroup index, track index inside group) for instant track switching.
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
                mainHandler.post {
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
                mainHandler.post {
                    result.success(openInternal(uri, headers, startPositionMs, autoPlay, externalSubs))
                }
            }
            "play" -> {
                mainHandler.post {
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
                    player?.seekTo(posMs.coerceAtLeast(0L))
                    result.success(true)
                }
            }
            "setRate" -> {
                val speed = (call.argument<Number>("speed")?.toFloat())?.coerceIn(0.25f, 4.0f) ?: 1.0f
                mainHandler.post {
                    player?.playbackParameters = PlaybackParameters(speed)
                    result.success(true)
                }
            }
            "setVolume" -> {
                val vol = (call.argument<Number>("volume")?.toFloat())?.coerceIn(0f, 2f) ?: 1f
                mainHandler.post {
                    player?.volume = vol.coerceIn(0f, 1f)
                    result.success(true)
                }
            }
            "setBoxFit" -> {
                val mode = (call.argument<Number>("mode")?.toInt()) ?: 0
                mainHandler.post {
                    aspectContainer?.resizeMode = when (mode) {
                        1 -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                        2 -> AspectRatioFrameLayout.RESIZE_MODE_FILL
                        else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
                    }
                    result.success(true)
                }
            }
            "setVideoZoom" -> {
                val scale = (call.argument<Number>("scale")?.toFloat())?.coerceIn(0.5f, 3.0f) ?: 1.0f
                mainHandler.post {
                    aspectContainer?.scaleX = scale
                    aspectContainer?.scaleY = scale
                    result.success(true)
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
                mainHandler.post {
                    selectSubtitleTrackInternal(id)
                    result.success(true)
                }
            }
            "setSubtitleStyle" -> {
                val fontSizeSp = (call.argument<Number>("fontSizeSp")?.toFloat())?.coerceIn(12f, 44f) ?: 20f
                val bold = call.argument<Boolean>("bold") ?: false
                val bottomPadding = (call.argument<Number>("bottomPaddingFraction")?.toFloat())?.coerceIn(0.02f, 0.25f) ?: 0.08f
                mainHandler.post {
                    applySubtitleStyleInternal(fontSizeSp, bold, bottomPadding)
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

    private fun initializeInternal(): Boolean {
        if (isInitialized && player != null) return true
        try {
            val contentView = activity.findViewById<ViewGroup>(android.R.id.content) ?: return false

            // Request wide-color / HDR window color mode on Android 8+ so SurfaceFlinger
            // engages the panel's 10-bit HDR / Dolby Vision display mode.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                previousColorMode = activity.window.colorMode
                activity.window.colorMode = ActivityInfo.COLOR_MODE_HDR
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

            val sv = SurfaceView(activity).apply {
                layoutParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                )
            }
            FiraFlutterOverlayHelper.applyVideoSurfaceZOrder(sv)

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

            val selector = DefaultTrackSelector(activity).apply {
                setParameters(
                    buildUponParameters()
                        .setAllowVideoMixedMimeTypeAdaptiveness(true)
                        .setAllowVideoNonSeamlessAdaptiveness(true)
                        .setExceedRendererCapabilitiesIfNecessary(true),
                )
            }

            val renderersFactory = DefaultRenderersFactory(activity)
                .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER)
                .setEnableDecoderFallback(true)

            val loadControl = DefaultLoadControl.Builder()
                .setBufferDurationsMs(
                    /* minBufferMs = */ 15_000,
                    /* maxBufferMs = */ 60_000,
                    /* bufferForPlaybackMs = */ 1_500,
                    /* bufferForPlaybackAfterRebufferMs = */ 3_000,
                )
                .build()

            val audioAttributes = AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build()

            val exo = ExoPlayer.Builder(activity, renderersFactory)
                .setTrackSelector(selector)
                .setLoadControl(loadControl)
                .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
                .build()

            exo.setVideoSurfaceView(sv)
            exo.addListener(playerListener)
            exo.addAnalyticsListener(analyticsListener)

            surfaceContainer = container
            aspectContainer = arfl
            surfaceView = sv
            subtitleView = subView
            trackSelector = selector
            player = exo
            droppedFramesTotal = 0
            currentVideoDecoderName = null
            currentAudioDecoderName = null
            isInitialized = true

            mainHandler.removeCallbacks(positionPoller)
            mainHandler.postDelayed(positionPoller, POSITION_POLL_MS)
            return true
        } catch (t: Throwable) {
            Log.e(TAG, "initializeInternal failed", t)
            dispose()
            return false
        }
    }

    private fun openInternal(
        rawUri: String,
        headers: Map<String, String>,
        startPositionMs: Long,
        autoPlay: Boolean,
        externalSubtitles: List<Map<String, Any?>>,
    ): Boolean {
        val exo = player ?: return false
        if (rawUri.isEmpty()) return false
        try {
            val mediaUri = toAndroidUri(rawUri)
            val httpFactory = DefaultHttpDataSource.Factory()
                .setAllowCrossProtocolRedirects(true)
                .setConnectTimeoutMs(15_000)
                .setReadTimeoutMs(20_000)
            if (headers.isNotEmpty()) {
                httpFactory.setDefaultRequestProperties(headers)
            }
            val dataSourceFactory = DefaultDataSource.Factory(activity, httpFactory)
            val mediaSourceFactory = DefaultMediaSourceFactory(dataSourceFactory)

            val itemBuilder = MediaItem.Builder().setUri(mediaUri)
            if (externalSubtitles.isNotEmpty()) {
                val subConfigs = externalSubtitles.mapNotNull { sub ->
                    val subUriRaw = sub["uri"]?.toString()?.trim().orEmpty()
                    if (subUriRaw.isEmpty()) return@mapNotNull null
                    val mime = guessSubtitleMime(subUriRaw) ?: return@mapNotNull null
                    MediaItem.SubtitleConfiguration.Builder(toAndroidUri(subUriRaw))
                        .setMimeType(mime)
                        .setLabel(sub["title"]?.toString()?.takeIf { it.isNotBlank() })
                        .setLanguage(sub["language"]?.toString()?.takeIf { it.isNotBlank() })
                        .build()
                }
                if (subConfigs.isNotEmpty()) {
                    itemBuilder.setSubtitleConfigurations(subConfigs)
                }
            }

            val mediaSource = mediaSourceFactory.createMediaSource(itemBuilder.build())
            exo.setMediaSource(mediaSource, startPositionMs.coerceAtLeast(0L))
            exo.playWhenReady = autoPlay
            exo.prepare()
            return true
        } catch (t: Throwable) {
            Log.e(TAG, "openInternal failed", t)
            emitEvent(mapOf("type" to "error", "message" to (t.message ?: "Media3 open failed")))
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

    private fun guessSubtitleMime(uri: String): String? {
        val lower = uri.substringBefore('?').lowercase()
        return when {
            lower.endsWith(".srt") -> MimeTypes.APPLICATION_SUBRIP
            lower.endsWith(".vtt") -> MimeTypes.TEXT_VTT
            lower.endsWith(".ttml") || lower.endsWith(".xml") -> MimeTypes.APPLICATION_TTML
            lower.endsWith(".ass") || lower.endsWith(".ssa") -> MimeTypes.TEXT_SSA
            else -> null
        }
    }

    private fun selectAudioTrackInternal(id: String) {
        val selector = trackSelector ?: return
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

    private fun applySubtitleStyleInternal(fontSizeSp: Float, bold: Boolean, bottomPaddingFraction: Float) {
        val sv = subtitleView ?: return
        val style = CaptionStyleCompat(
            Color.WHITE,
            Color.TRANSPARENT,
            Color.TRANSPARENT,
            CaptionStyleCompat.EDGE_TYPE_OUTLINE,
            Color.BLACK,
            if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT,
        )
        sv.setStyle(style)
        sv.setFixedTextSize(TypedValue.COMPLEX_UNIT_SP, fontSizeSp)
        sv.setBottomPaddingFraction(bottomPaddingFraction)
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            emitPlaybackState()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            emitPlaybackState()
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width <= 0 || videoSize.height <= 0) return
            val aspect = (videoSize.width * videoSize.pixelWidthHeightRatio) / videoSize.height.toFloat()
            if (aspect.isFinite() && aspect > 0f) {
                aspectContainer?.setAspectRatio(aspect)
            }
            val fps = player?.videoFormat?.frameRate?.takeIf { it > 0f }?.toDouble()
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
            emitTracksSnapshot(tracks)
            emitTelemetrySnapshot()
        }

        override fun onCues(cueGroup: CueGroup) {
            subtitleView?.setCues(cueGroup.cues)
        }

        override fun onPlayerError(error: PlaybackException) {
            Log.w(TAG, "Media3 PlaybackException (${error.errorCodeName}): ${error.message}")
            emitEvent(
                mapOf(
                    "type" to "error",
                    "code" to error.errorCodeName,
                    "message" to "${error.errorCodeName}: ${error.message ?: "decoder error"}",
                ),
            )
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
        emitEvent(
            mapOf(
                "type" to "state",
                "playing" to exo.isPlaying,
                "buffering" to (exo.playbackState == Player.STATE_BUFFERING),
                "completed" to (exo.playbackState == Player.STATE_ENDED),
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
                        subList.add(
                            mapOf(
                                "id" to id,
                                "title" to (fmt.label ?: fmt.language ?: "Subtitle ${subOrdinal - 1}"),
                                "language" to fmt.language,
                                "codec" to (fmt.codecs ?: fmt.sampleMimeType),
                                "selected" to selected,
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
        val vf = exo.videoFormat
        val af = exo.audioFormat
        val colorInfo = vf?.colorInfo
        val mime = vf?.sampleMimeType?.lowercase().orEmpty()
        val codecs = vf?.codecs?.lowercase().orEmpty()
        val isDv = mime == MimeTypes.VIDEO_DOLBY_VISION ||
            codecs.startsWith("dvh1") ||
            codecs.startsWith("dvhe") ||
            codecs.startsWith("dav1") ||
            (currentVideoDecoderName?.lowercase()?.contains("dv") == true)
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

        emitEvent(
            mapOf(
                "type" to "telemetry",
                "decoderName" to (currentVideoDecoderName ?: "MediaCodec HW"),
                "videoCodec" to (vf?.codecs ?: vf?.sampleMimeType),
                "audioCodec" to (af?.sampleMimeType ?: currentAudioDecoderName),
                "audioCodecDesc" to (af?.codecs ?: af?.sampleMimeType),
                "audioChannels" to af?.channelCount?.takeIf { it > 0 },
                "width" to vf?.width?.takeIf { it > 0 },
                "height" to vf?.height?.takeIf { it > 0 },
                "fps" to vf?.frameRate?.takeIf { it > 0f }?.toDouble(),
                "droppedFrames" to droppedFramesTotal,
                "videoBitrateBps" to vf?.bitrate?.takeIf { it > 0 }?.toDouble(),
                "isDolbyVision" to isDv,
                "dolbyVisionProfile" to dvProfile,
                "isHdr" to isHdr,
                "transfer" to transfer,
                "primaries" to primaries,
                "colorMatrix" to if (isDv) "dolbyvision" else primaries,
            ),
        )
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
        mainHandler.removeCallbacks(positionPoller)
        audioTrackMap.clear()
        subtitleTrackMap.clear()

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
            FiraFlutterOverlayHelper.restoreFlutterZOrder(contentView)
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
