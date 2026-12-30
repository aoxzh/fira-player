// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.net.Uri
import android.os.Handler
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Tracks Media3 decoder/bandwidth/dropped-frame telemetry via
 * [AnalyticsListener], manages background executors for chapter probing and
 * screenshot PNG encoding, and emits `telemetry` and `chapters` events.
 */
@OptIn(UnstableApi::class)
internal class FiraMedia3TelemetryCollector(
    private val mainHandler: Handler,
    private val presentation: FiraMedia3VideoPresentation,
    private val subtitleDelayScheduler: FiraSubtitleDelayScheduler,
    private val generationProvider: () -> Int,
    private val isInitializedProvider: () -> Boolean,
    private val playerProvider: () -> ExoPlayer?,
    private val onVideoFormatChanged: () -> Unit,
    private val onAudioFormatChanged: (Format) -> Unit,
    private val onEmitEvent: (Map<String, Any?>) -> Unit,
) {
    companion object {
        private const val TAG = "FiraMedia3Telemetry"
    }

    var bandwidthMeter: DefaultBandwidthMeter? = null
    var latestVideoInputFormat: Format? = null
        private set
    var latestAudioInputFormat: Format? = null
        private set
    var hasEmittedChaptersForCurrentMedia: Boolean = false

    private var currentVideoDecoderName: String? = null
    private var currentAudioDecoderName: String? = null
    private var droppedFramesTotal: Int = 0
    private var latestBandwidthBitrateBps: Double? = null
    private var latestNetworkSpeedBytesPerSec: Double? = null
    private var chapterProbeGeneration: Long = 0L

    private val executorLock = Any()
    private var chapterProbeExecutor: ExecutorService? = null
    private var screenshotExecutor: ExecutorService? = null

    val analyticsListener: AnalyticsListener = object : AnalyticsListener {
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
            onVideoFormatChanged()
            emitTelemetrySnapshot()
        }

        override fun onAudioInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            latestAudioInputFormat = format
            onAudioFormatChanged(format)
            emitTelemetrySnapshot()
        }

        override fun onBandwidthEstimate(
            eventTime: AnalyticsListener.EventTime,
            totalLoadTimeMs: Int,
            totalBytesLoaded: Long,
            bitrateEstimate: Long,
        ) {
            if (bitrateEstimate > 0L) latestBandwidthBitrateBps = bitrateEstimate.toDouble()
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

    fun resetCounters() {
        droppedFramesTotal = 0
        currentVideoDecoderName = null
        currentAudioDecoderName = null
        latestVideoInputFormat = null
        latestAudioInputFormat = null
        latestBandwidthBitrateBps = null
        latestNetworkSpeedBytesPerSec = null
        hasEmittedChaptersForCurrentMedia = false
    }

    fun emitTelemetrySnapshot() {
        val exo = playerProvider() ?: return
        val bufferedAheadSec =
            ((exo.bufferedPosition - exo.currentPosition).coerceAtLeast(0L)).toDouble() / 1000.0
        val meterBitrate = bandwidthMeter?.bitrateEstimate?.takeIf { it > 0L }?.toDouble()
        onEmitEvent(
            presentation.buildTelemetryEventPayload(
                generation = generationProvider(),
                videoFormat = exo.videoFormat,
                audioFormat = exo.audioFormat ?: latestAudioInputFormat,
                currentVideoDecoderName = currentVideoDecoderName,
                currentAudioDecoderName = currentAudioDecoderName,
                droppedFramesTotal = droppedFramesTotal,
                latestVideoInputFormat = latestVideoInputFormat,
                latestBandwidthBitrateBps = latestBandwidthBitrateBps,
                latestNetworkSpeedBytesPerSec = latestNetworkSpeedBytesPerSec,
                meterBitrate = meterBitrate,
                bufferedAheadSec = bufferedAheadSec,
            ),
        )
    }

    fun emitChaptersSnapshot(chapters: List<FiraMedia3ChapterExtractor.ChapterItem>) {
        if (chapters.isEmpty()) return
        hasEmittedChaptersForCurrentMedia = true
        onEmitEvent(
            mapOf(
                "type" to "chapters",
                "generation" to generationProvider(),
                "chapters" to chapters.map { it.toEventMap() },
            ),
        )
    }

    fun launchBackgroundChapterProbe(
        rawUri: String,
        headers: Map<String, String>,
        allowInsecureTls: Boolean,
    ) {
        val gen = ++chapterProbeGeneration
        try {
            getOrCreateChapterProbeExecutor().execute {
                val probed = FiraMedia3ChapterExtractor.probeMatroskaChapters(rawUri, headers, allowInsecureTls)
                if (probed.isEmpty()) return@execute
                mainHandler.post {
                    if (isInitializedProvider() && gen == chapterProbeGeneration && !hasEmittedChaptersForCurrentMedia) {
                        emitChaptersSnapshot(probed)
                    }
                }
            }
        } catch (_: Throwable) {
        }
    }

    fun indexLocalExternalSubtitleCuesAsync(subUriRaw: String) {
        val trimmed = subUriRaw.trim()
        if (trimmed.isEmpty()) return
        val lower = trimmed.substringBefore('?').substringBefore('#').lowercase()
        if (!lower.endsWith(".srt") && !lower.endsWith(".vtt")) return
        val localFile = when {
            trimmed.startsWith("file://", ignoreCase = true) -> Uri.parse(trimmed).path?.let { File(it) }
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

    fun getOrCreateScreenshotExecutor(): ExecutorService = synchronized(executorLock) {
        screenshotExecutor?.takeIf { !it.isShutdown }
            ?: Executors.newSingleThreadExecutor { Thread(it, "fira-media3-screenshot").apply { isDaemon = true } }
                .also { screenshotExecutor = it }
    }

    fun dispose() {
        chapterProbeGeneration++
        resetCounters()
        bandwidthMeter = null
        synchronized(executorLock) {
            chapterProbeExecutor?.shutdownNow()
            chapterProbeExecutor = null
            screenshotExecutor?.shutdownNow()
            screenshotExecutor = null
        }
    }

    private fun getOrCreateChapterProbeExecutor(): ExecutorService = synchronized(executorLock) {
        chapterProbeExecutor?.takeIf { !it.isShutdown }
            ?: Executors.newSingleThreadExecutor { Thread(it, "fira-media3-chapters").apply { isDaemon = true } }
                .also { chapterProbeExecutor = it }
    }
}
