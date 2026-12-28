package dev.fira.fira_player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.min

/**
 * Media3 [BaseAudioProcessor] implementing real-time audio sync delay (`audio-delay`).
 *
 * - Positive delay (`delayMs > 0`): circular PCM ring buffer pre-filled with silence
 *   so audio plays later by `delayMs` with zero heap churn during steady playback.
 * - Negative delay (`delayMs < 0`): discards leading frames on flush / transition with
 *   a short linear fade-in ramp to eliminate audible clicks or pops.
 * - Zero delay (`delayMs == 0`): fast-path pass-through copy; processor remains active
 *   for linear PCM so live runtime adjustments take effect on the very next audio frame.
 */
@OptIn(UnstableApi::class)
internal class FiraAudioDelayProcessor : BaseAudioProcessor() {

    companion object {
        const val MIN_DELAY_MS = -5_000
        const val MAX_DELAY_MS = 5_000
        private const val FADE_RAMP_MS = 4
    }

    @Volatile
    private var requestedDelayMs: Int = 0

    private var activeDelayMs: Int = 0
    private var bytesPerFrame: Int = 0
    private var sampleRateHz: Int = 0
    private var encoding: Int = C.ENCODING_INVALID
    private var channelCount: Int = 0

    // Circular ring buffer used when activeDelayMs > 0.
    private var ringBuffer: ByteArray = ByteArray(0)
    private var ringIndex: Int = 0

    // Reusable scratch buffer for circular ring copies on the audio render thread (zero per-frame GC).
    private val scratchBuffer: ByteArray = ByteArray(8192)

    // Bytes to drop when activeDelayMs < 0 (applied after flush or negative delta).
    private var skipBytesRemaining: Int = 0

    // Short fade-in ramp after discontinuities to avoid audio pops.
    private var fadeInFramesTotal: Int = 0
    private var fadeInFramesDone: Int = 0

    fun setDelayMs(delayMs: Int) {
        requestedDelayMs = delayMs.coerceIn(MIN_DELAY_MS, MAX_DELAY_MS)
    }

    fun getDelayMs(): Int = requestedDelayMs

    fun hasNonZeroDelay(): Boolean = requestedDelayMs != 0

    override fun isActive(): Boolean = inputAudioFormat != AudioFormat.NOT_SET

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        if (!Util.isEncodingLinearPcm(inputAudioFormat.encoding) ||
            inputAudioFormat.sampleRate <= 0 ||
            inputAudioFormat.channelCount <= 0
        ) {
            return AudioFormat.NOT_SET
        }
        val frameSize = Util.getPcmFrameSize(inputAudioFormat.encoding, inputAudioFormat.channelCount)
        if (frameSize <= 0) {
            return AudioFormat.NOT_SET
        }
        bytesPerFrame = frameSize
        sampleRateHz = inputAudioFormat.sampleRate
        encoding = inputAudioFormat.encoding
        channelCount = inputAudioFormat.channelCount
        return inputAudioFormat
    }

    override fun onFlush() {
        val target = requestedDelayMs
        activeDelayMs = target
        ringIndex = 0
        if (target > 0) {
            val neededBytes = delayMsToBytes(target)
            ringBuffer = if (neededBytes > 0) ByteArray(neededBytes) else ByteArray(0)
            skipBytesRemaining = 0
        } else {
            ringBuffer = ByteArray(0)
            skipBytesRemaining = if (target < 0) delayMsToBytes(-target) else 0
        }
        armFadeInRamp()
    }

    override fun onReset() {
        activeDelayMs = 0
        bytesPerFrame = 0
        sampleRateHz = 0
        encoding = C.ENCODING_INVALID
        channelCount = 0
        ringBuffer = ByteArray(0)
        ringIndex = 0
        skipBytesRemaining = 0
        fadeInFramesTotal = 0
        fadeInFramesDone = 0
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining <= 0) return

        syncRequestedDelayLocked()

        // Fast path: no delay and no pending skip or fade.
        if (activeDelayMs == 0 && skipBytesRemaining == 0 && fadeInFramesDone >= fadeInFramesTotal) {
            val out = replaceOutputBuffer(remaining)
            out.put(inputBuffer)
            out.flip()
            return
        }

        // Negative delay path: discard up to skipBytesRemaining frames cleanly.
        if (skipBytesRemaining > 0) {
            val toSkip = min(remaining, skipBytesRemaining)
            val alignedSkip = alignToFrame(toSkip)
            if (alignedSkip > 0) {
                inputBuffer.position(inputBuffer.position() + alignedSkip)
                skipBytesRemaining -= alignedSkip
                if (skipBytesRemaining < bytesPerFrame) {
                    skipBytesRemaining = 0
                }
            }
            val afterSkip = inputBuffer.remaining()
            if (afterSkip <= 0) return
            val out = replaceOutputBuffer(afterSkip)
            out.put(inputBuffer)
            out.flip()
            applyFadeInIfNeeded(out)
            return
        }

        // Zero delay with active fade-in ramp.
        if (activeDelayMs <= 0 || ringBuffer.isEmpty()) {
            val out = replaceOutputBuffer(remaining)
            out.put(inputBuffer)
            out.flip()
            applyFadeInIfNeeded(out)
            return
        }

        // Positive delay circular ring buffer path:
        // Read delayed audio from ring[ringIndex..] and write incoming audio in place.
        val out = replaceOutputBuffer(remaining)
        val cap = ringBuffer.size
        var left = remaining
        val scratch = scratchBuffer

        while (left > 0) {
            val chunk = min(left, scratch.size)
            inputBuffer.get(scratch, 0, chunk)
            var offset = 0
            while (offset < chunk) {
                val contiguous = min(chunk - offset, cap - ringIndex)
                out.put(ringBuffer, ringIndex, contiguous)
                System.arraycopy(scratch, offset, ringBuffer, ringIndex, contiguous)
                ringIndex += contiguous
                if (ringIndex >= cap) {
                    ringIndex = 0
                }
                offset += contiguous
            }
            left -= chunk
        }

        out.flip()
        applyFadeInIfNeeded(out)
    }

    private fun syncRequestedDelayLocked() {
        val target = requestedDelayMs
        if (target == activeDelayMs) return

        val prevDelayMs = activeDelayMs
        activeDelayMs = target

        if (target > 0) {
            val newSize = delayMsToBytes(target)
            if (newSize <= 0) {
                ringBuffer = ByteArray(0)
                ringIndex = 0
                skipBytesRemaining = 0
            } else {
                val nextRing = ByteArray(newSize)
                // Preserve the most recent buffered tail when resizing an existing positive ring.
                if (ringBuffer.isNotEmpty()) {
                    val oldCap = ringBuffer.size
                    val copyLen = alignToFrame(min(oldCap, newSize))
                    val startPos = (ringIndex - copyLen + oldCap) % oldCap
                    val firstPart = min(copyLen, oldCap - startPos)
                    System.arraycopy(ringBuffer, startPos, nextRing, newSize - copyLen, firstPart)
                    val secondPart = copyLen - firstPart
                    if (secondPart > 0) {
                        System.arraycopy(ringBuffer, 0, nextRing, newSize - copyLen + firstPart, secondPart)
                    }
                }
                ringBuffer = nextRing
                ringIndex = 0
                skipBytesRemaining = 0
            }
        } else {
            ringBuffer = ByteArray(0)
            ringIndex = 0
            skipBytesRemaining = when {
                // Discarding the positive ring buffer already advances output by prevDelayMs
                // back to 0 ms; only skip an additional |-target| ms if target is negative.
                prevDelayMs > 0 -> if (target < 0) delayMsToBytes(-target) else 0
                // Moving more negative from 0 or an existing negative delay: skip only the delta.
                target < prevDelayMs -> (skipBytesRemaining + delayMsToBytes(prevDelayMs - target))
                    .coerceAtMost(delayMsToBytes(MAX_DELAY_MS))
                else -> 0
            }
        }
        armFadeInRamp()
    }

    private fun delayMsToBytes(ms: Int): Int {
        if (ms <= 0 || sampleRateHz <= 0 || bytesPerFrame <= 0) return 0
        val frames = (sampleRateHz.toLong() * ms.toLong()) / 1000L
        val rawBytes = frames * bytesPerFrame.toLong()
        // Cap at ~16 MiB per stream to stay safe on low-RAM Android TV boxes.
        val capped = rawBytes.coerceIn(0L, 16L * 1024L * 1024L).toInt()
        return alignToFrame(capped)
    }

    private fun alignToFrame(bytes: Int): Int {
        if (bytesPerFrame <= 0) return 0
        return (bytes / bytesPerFrame) * bytesPerFrame
    }

    private fun armFadeInRamp() {
        fadeInFramesTotal = if (sampleRateHz > 0) {
            ((sampleRateHz.toLong() * FADE_RAMP_MS) / 1000L).toInt().coerceAtLeast(1)
        } else {
            0
        }
        fadeInFramesDone = 0
    }

    private fun applyFadeInIfNeeded(buffer: ByteBuffer) {
        if (fadeInFramesDone >= fadeInFramesTotal || fadeInFramesTotal <= 0 || channelCount <= 0) return
        if (encoding != C.ENCODING_PCM_16BIT && encoding != C.ENCODING_PCM_FLOAT) {
            fadeInFramesDone = fadeInFramesTotal
            return
        }
        val dup = buffer.duplicate().order(ByteOrder.nativeOrder())
        val totalFramesInBuf = dup.remaining() / bytesPerFrame
        val framesToRamp = min(totalFramesInBuf, fadeInFramesTotal - fadeInFramesDone)
        if (encoding == C.ENCODING_PCM_16BIT) {
            for (f in 0 until framesToRamp) {
                val gain = (fadeInFramesDone + f).toFloat() / fadeInFramesTotal.toFloat()
                val basePos = f * bytesPerFrame
                for (ch in 0 until channelCount) {
                    val samplePos = basePos + ch * 2
                    val sample = dup.getShort(samplePos)
                    dup.putShort(samplePos, (sample * gain).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort())
                }
            }
        } else if (encoding == C.ENCODING_PCM_FLOAT) {
            for (f in 0 until framesToRamp) {
                val gain = (fadeInFramesDone + f).toFloat() / fadeInFramesTotal.toFloat()
                val basePos = f * bytesPerFrame
                for (ch in 0 until channelCount) {
                    val samplePos = basePos + ch * 4
                    val sample = dup.getFloat(samplePos)
                    dup.putFloat(samplePos, sample * gain)
                }
            }
        }
        fadeInFramesDone += framesToRamp
    }
}
