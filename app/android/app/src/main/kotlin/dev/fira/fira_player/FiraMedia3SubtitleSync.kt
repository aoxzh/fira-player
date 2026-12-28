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
import java.io.File
import kotlin.math.abs

/**
 * Wraps Media3's [DefaultSubtitleParserFactory] to shift parsed subtitle cue timestamps
 * when negative subtitle delay (`delayMs < 0`, cues appear earlier) is active, and
 * optionally records parsed cue start timestamps for relative subtitle line navigation.
 *
 * Positive delays (`delayMs > 0`, cues appear later) are handled instantaneously without
 * re-parsing by [FiraSubtitleDelayScheduler] so live adjustments require zero re-buffering.
 */
@OptIn(UnstableApi::class)
internal class FiraOffsetSubtitleParserFactory(
    private val delegate: SubtitleParser.Factory = DefaultSubtitleParserFactory(),
    private val onCueStartMs: ((Long) -> Unit)? = null,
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
                val cueObserver = onCueStartMs
                if (shiftUs == 0L && cueObserver == null) {
                    inner.parse(data, offset, length, outputOptions, output)
                    return
                }
                inner.parse(data, offset, length, outputOptions) { item ->
                    val shiftedStart = if (item.startTimeUs == C.TIME_UNSET) {
                        C.TIME_UNSET
                    } else {
                        (item.startTimeUs + shiftUs).coerceAtLeast(0L)
                    }
                    if (cueObserver != null && shiftedStart != C.TIME_UNSET && item.cues.isNotEmpty()) {
                        cueObserver(shiftedStart / 1_000L)
                    }
                    output.accept(
                        if (shiftUs == 0L) item
                        else CuesWithTiming(item.cues, shiftedStart, item.durationUs),
                    )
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
 * Thread-safe cue-timestamp index + external SRT/WebVTT cue parser for Android Media3
 * relative subtitle line navigation (`-1` prev / `0` repeat / `+1` next).
 */
internal class FiraSubtitleCueIndex {

    companion object {
        private const val MAX_TRACKED_CUES = 20_000
        private const val DEFAULT_RECORD_DEDUPE_MS = 150L
        const val CUE_BOUNDARY_TOLERANCE_MS = 100L
        private val TIMESTAMP_RE = Regex("""^(\d{1,3}):(\d{2})(?::(\d{2}))?[.,](\d{1,3})$""")
    }

    private val lock = Any()
    private val cueStartsMs = ArrayList<Long>()

    /** Returns an immutable snapshot of sorted cue start timestamps (ms). */
    fun snapshot(): List<Long> = synchronized(lock) { cueStartsMs.toList() }

    /** Number of indexed cue start timestamps. */
    val size: Int
        get() = synchronized(lock) { cueStartsMs.size }

    /** Clears all indexed cue timestamps (call on media open / subtitle track switch). */
    fun clear() = synchronized(lock) {
        cueStartsMs.clear()
    }

    /**
     * Records a subtitle cue start timestamp (ms) into the sorted cue index,
     * deduplicating near-identical timestamps within [dedupeWindowMs].
     */
    fun recordSubtitleCueStart(
        startMs: Long,
        dedupeWindowMs: Long = DEFAULT_RECORD_DEDUPE_MS,
    ): Boolean {
        if (startMs < 0L) return false
        val window = dedupeWindowMs.coerceAtLeast(0L)
        return synchronized(lock) {
            insertSortedLocked(startMs, window)
        }
    }

    /**
     * Parses external SRT or WebVTT subtitle content into the cue-timestamp index.
     *
     * Supports UTF-8 BOM, `WEBVTT` headers, `NOTE`/`STYLE`/`REGION` blocks,
     * `HH:MM:SS,mmm` / `HH:MM:SS.mmm` / short WebVTT `MM:SS.mmm` timestamps,
     * and trailing WebVTT cue settings. Returns the number of parsed cues.
     */
    fun loadExternalSubtitleCues(
        rawContent: String,
        replaceExisting: Boolean = true,
    ): Int {
        val parsed = parseSrtOrVttCueStartsMs(rawContent)
        synchronized(lock) {
            if (replaceExisting) {
                cueStartsMs.clear()
            }
            for (startMs in parsed) {
                insertSortedLocked(startMs, dedupeWindowMs = 0L)
            }
        }
        return parsed.size
    }

    /**
     * Convenience overload that reads a local SRT/WebVTT file as UTF-8 and
     * loads its cue start timestamps into the index.
     */
    fun loadExternalSubtitleCues(
        file: File,
        replaceExisting: Boolean = true,
    ): Int {
        if (!file.exists() || !file.isFile) return 0
        val content = try {
            file.readText(Charsets.UTF_8)
        } catch (_: Throwable) {
            return 0
        }
        return loadExternalSubtitleCues(content, replaceExisting = replaceExisting)
    }

    /**
     * Resolves the target playback position (ms) for a relative subtitle jump:
     * - `delta < 0` (`-1`): previous subtitle cue
     * - `delta == 0`: repeat start of current subtitle cue
     * - `delta > 0` (`+1`): next subtitle cue
     *
     * Returns `null` when no indexed cue matches the requested direction.
     */
    fun findRelativeCuePositionMs(currentPosMs: Long, delta: Int): Long? {
        val pos = currentPosMs.coerceAtLeast(0L)
        val step = delta.coerceIn(-1, 1)
        return synchronized(lock) {
            if (cueStartsMs.isEmpty()) return@synchronized null

            val threshold = pos + CUE_BOUNDARY_TOLERANCE_MS
            var lo = 0
            var hi = cueStartsMs.size - 1
            var currentIdx = -1
            while (lo <= hi) {
                val mid = (lo + hi) ushr 1
                if (cueStartsMs[mid] <= threshold) {
                    currentIdx = mid
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }

            when {
                step == 0 -> if (currentIdx >= 0) cueStartsMs[currentIdx] else null
                step < 0 -> {
                    val targetIdx = currentIdx + step
                    if (currentIdx < 0 || targetIdx < 0) null else cueStartsMs[targetIdx]
                }
                else -> {
                    val targetIdx = currentIdx + step
                    if (targetIdx < 0 || targetIdx >= cueStartsMs.size) null else cueStartsMs[targetIdx]
                }
            }
        }
    }

    private fun insertSortedLocked(startMs: Long, dedupeWindowMs: Long): Boolean {
        val idx = cueStartsMs.binarySearch(startMs)
        if (idx >= 0) return false
        val insertAt = -(idx + 1)
        if (dedupeWindowMs > 0L) {
            if (insertAt > 0 && abs(startMs - cueStartsMs[insertAt - 1]) <= dedupeWindowMs) {
                return false
            }
            if (insertAt < cueStartsMs.size && abs(cueStartsMs[insertAt] - startMs) <= dedupeWindowMs) {
                return false
            }
        }
        if (cueStartsMs.size >= MAX_TRACKED_CUES) {
            return false
        }
        cueStartsMs.add(insertAt, startMs)
        return true
    }

    internal fun parseSrtOrVttCueStartsMs(rawContent: String): List<Long> {
        if (rawContent.isBlank()) return emptyList()
        val normalized = rawContent
            .removePrefix("\uFEFF")
            .replace("\r\n", "\n")
            .replace("\r", "\n")

        val blocks = normalized.split(Regex("""\n{2,}"""))
        val starts = ArrayList<Long>()
        for (block in blocks) {
            val trimmed = block.trim()
            if (trimmed.isEmpty()) continue
            val upper = trimmed.uppercase()
            if (upper.startsWith("NOTE") || upper.startsWith("STYLE") || upper.startsWith("REGION")) {
                continue
            }
            for (rawLine in trimmed.split('\n')) {
                val line = rawLine.trim()
                val arrowIdx = line.indexOf("-->")
                if (arrowIdx <= 0) continue
                val leftToken = line.substring(0, arrowIdx).trim()
                    .split(Regex("""\s+""")).lastOrNull() ?: continue
                val rightPart = line.substring(arrowIdx + 3).trim()
                val rightToken = rightPart.split(Regex("""\s+""")).firstOrNull() ?: continue
                val startMs = parseTimestampMs(leftToken)
                val endMs = parseTimestampMs(rightToken)
                if (startMs != null && endMs != null && endMs >= startMs) {
                    starts.add(startMs)
                    break
                }
            }
        }
        if (starts.isEmpty()) return emptyList()
        starts.sort()
        val deduped = ArrayList<Long>(starts.size)
        for (ts in starts) {
            if (deduped.isEmpty() || deduped.last() != ts) {
                deduped.add(ts)
            }
        }
        return deduped
    }

    private fun parseTimestampMs(token: String): Long? {
        val match = TIMESTAMP_RE.matchEntire(token.trim()) ?: return null
        val p1 = match.groupValues[1].toLongOrNull() ?: return null
        val p2 = match.groupValues[2].toLongOrNull() ?: return null
        val p3Str = match.groupValues[3]
        val msStr = match.groupValues[4]

        val hours: Long
        val minutes: Long
        val seconds: Long
        if (p3Str.isNotEmpty()) {
            hours = p1
            minutes = p2
            seconds = p3Str.toLongOrNull() ?: return null
        } else {
            hours = 0L
            minutes = p1
            seconds = p2
        }
        if (minutes >= 60L || seconds >= 60L) return null

        val millis = msStr.padEnd(3, '0').substring(0, 3).toLongOrNull() ?: return null
        return ((hours * 3600L + minutes * 60L + seconds) * 1000L) + millis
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

    /** Cue-timestamp index for Media3 prev/repeat/next subtitle line navigation. */
    val cueIndex: FiraSubtitleCueIndex = FiraSubtitleCueIndex()

    fun recordSubtitleCueStart(startMs: Long): Boolean =
        cueIndex.recordSubtitleCueStart(startMs)

    fun loadExternalSubtitleCues(rawContent: String, replaceExisting: Boolean = true): Int =
        cueIndex.loadExternalSubtitleCues(rawContent, replaceExisting = replaceExisting)

    fun loadExternalSubtitleCues(file: File, replaceExisting: Boolean = true): Int =
        cueIndex.loadExternalSubtitleCues(file, replaceExisting = replaceExisting)

    fun findRelativeCuePositionMs(currentPosMs: Long, delta: Int): Long? =
        cueIndex.findRelativeCuePositionMs(currentPosMs, delta)

    fun clearCueIndex() = cueIndex.clear()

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
        if (cues.isNotEmpty() && currentMediaPositionMs >= 0L) {
            cueIndex.recordSubtitleCueStart(currentMediaPositionMs)
        }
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

    fun clearPendingAndResetHistory(
        clearView: Boolean = true,
        clearCueIndex: Boolean = false,
    ) {
        cancelPendingLocked()
        recentHistory.clear()
        if (clearCueIndex) {
            cueIndex.clear()
        }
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
