package dev.fira.fira_player

import android.os.Handler
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.text.Cue
import androidx.media3.common.util.Consumer
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.text.CuesWithTiming
import androidx.media3.extractor.text.DefaultSubtitleParserFactory
import androidx.media3.extractor.text.SubtitleParser
import kotlin.math.abs

/**
 * Wraps Media3's [DefaultSubtitleParserFactory] to shift parsed subtitle cue timestamps
 * when negative subtitle delay (`delayMs < 0`, cues appear earlier) is active.
 *
 * Positive delays (`delayMs > 0`, cues appear later) are handled instantaneously without
 * re-parsing by [FiraSubtitleDelayScheduler] so live adjustments require zero re-buffering.
 */
@OptIn(UnstableApi::class)
internal class FiraOffsetSubtitleParserFactory(
    private val delegate: SubtitleParser.Factory = DefaultSubtitleParserFactory(),
) : SubtitleParser.Factory {

    @Volatile
    var negativeOffsetUs: Long = 0L

    override fun supportsFormat(format: Format): Boolean = delegate.supportsFormat(format)

    override fun getCueReplacementBehavior(format: Format): Int =
        delegate.getCueReplacementBehavior(format)

    override fun create(format: Format): SubtitleParser {
        val inner = delegate.create(format)
        return object : SubtitleParser {
            override fun parse(
                data: ByteArray,
                offset: Int,
                length: Int,
                outputOptions: SubtitleParser.OutputOptions,
                output: Consumer<CuesWithTiming>,
            ) {
                val shiftUs = negativeOffsetUs
                if (shiftUs == 0L) {
                    inner.parse(data, offset, length, outputOptions, output)
                    return
                }
                inner.parse(data, offset, length, outputOptions) { item ->
                    val shiftedStart = if (item.startTimeUs == C.TIME_UNSET) {
                        C.TIME_UNSET
                    } else {
                        (item.startTimeUs + shiftUs).coerceAtLeast(0L)
                    }
                    output.accept(CuesWithTiming(item.cues, shiftedStart, item.durationUs))
                }
            }

            override fun reset() {
                inner.reset()
            }

            override fun getCueReplacementBehavior(): Int = inner.cueReplacementBehavior
        }
    }
}

/**
 * Main-thread cue delay scheduler for positive subtitle sync delay (`delayMs > 0`).
 *
 * Schedules incoming Media3 cues by `positiveDelayMs`, cancels stale pending dispatches
 * immediately on seek/stop/track-change via an epoch counter, and keeps a small recent
 * history so live delay reductions re-sync visible captions without waiting for the next cue.
 */
internal class FiraSubtitleDelayScheduler(
    private val handler: Handler,
    private val renderCues: (List<Cue>) -> Unit,
) {
    private data class RecordedCue(
        val mediaPositionMs: Long,
        val cues: List<Cue>,
    )

    companion object {
        const val MIN_DELAY_MS = -10_000
        const val MAX_DELAY_MS = 10_000
        private const val MAX_HISTORY = 48
    }

    private var positiveDelayMs: Long = 0L
    private var epoch: Long = 0L
    private val pendingRunnables = ArrayList<Runnable>()
    private val recentHistory = ArrayDeque<RecordedCue>()

    fun setPositiveDelayMs(delayMs: Long, currentMediaPositionMs: Long) {
        val clamped = delayMs.coerceIn(0L, MAX_DELAY_MS.toLong())
        if (clamped == positiveDelayMs) return
        positiveDelayMs = clamped
        cancelPendingLocked()

        // Re-sync visible cue immediately from recent history when available.
        val targetCueTime = (currentMediaPositionMs - clamped).coerceAtLeast(0L)
        val matched = recentHistory.lastOrNull { it.mediaPositionMs <= targetCueTime }
        if (matched != null && abs(targetCueTime - matched.mediaPositionMs) <= 12_000L) {
            renderCues(matched.cues)
        } else if (clamped == 0L) {
            renderCues(recentHistory.lastOrNull()?.cues ?: emptyList())
        }
    }

    fun onIncomingCues(cues: List<Cue>, currentMediaPositionMs: Long) {
        recentHistory.addLast(RecordedCue(currentMediaPositionMs, cues))
        while (recentHistory.size > MAX_HISTORY) {
            recentHistory.removeFirst()
        }

        val delay = positiveDelayMs
        if (delay <= 0L) {
            renderCues(cues)
            return
        }

        val scheduledEpoch = epoch
        lateinit var runnable: Runnable
        runnable = Runnable {
            pendingRunnables.remove(runnable)
            if (epoch == scheduledEpoch) {
                renderCues(cues)
            }
        }
        pendingRunnables.add(runnable)
        handler.postDelayed(runnable, delay)
    }

    fun clearPendingAndResetHistory(clearView: Boolean = true) {
        cancelPendingLocked()
        recentHistory.clear()
        if (clearView) {
            renderCues(emptyList())
        }
    }

    private fun cancelPendingLocked() {
        epoch++
        for (r in pendingRunnables) {
            handler.removeCallbacks(r)
        }
        pendingRunnables.clear()
    }
}
