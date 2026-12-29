package dev.fira.fira_player

import android.content.Context
import android.media.AudioFormat as AndroidAudioFormat
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.LoudnessEnhancer
import android.os.Build
import android.util.Log
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioCapabilities
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.log10
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Resolves Media3 [AudioCapabilities] and [TrackSelectionParameters.AudioOffloadPreferences]
 * honoring Fira Player's `FiraAudioPassthroughMode` (`off`, `all`, `dolbyOnly`, `dtsOnly`).
 */
@OptIn(UnstableApi::class)
internal object FiraMedia3PassthroughHelper {
    const val MODE_OFF = "off"
    const val MODE_ALL = "all"
    const val MODE_DOLBY_ONLY = "dolbyOnly"
    const val MODE_DTS_ONLY = "dtsOnly"

    private val DOLBY_ENCODINGS = intArrayOf(
        AndroidAudioFormat.ENCODING_AC3,
        AndroidAudioFormat.ENCODING_E_AC3,
        AndroidAudioFormat.ENCODING_E_AC3_JOC,
        AndroidAudioFormat.ENCODING_DOLBY_TRUEHD,
        AndroidAudioFormat.ENCODING_AC4,
    )

    private val DTS_ENCODINGS = intArrayOf(
        AndroidAudioFormat.ENCODING_DTS,
        AndroidAudioFormat.ENCODING_DTS_HD,
        // ENCODING_DTS_UHD_P2 = 30 (API 34+ DTS:X Profile 2)
        30,
    )

    fun normalizeMode(raw: String?): String = when (raw?.trim()?.lowercase()) {
        "all" -> MODE_ALL
        "dolbyonly", "dolby_only", "dolby" -> MODE_DOLBY_ONLY
        "dtsonly", "dts_only", "dts" -> MODE_DTS_ONLY
        else -> MODE_OFF
    }

    fun isPassthroughEnabled(mode: String): Boolean = normalizeMode(mode) != MODE_OFF

    fun resolveAudioCapabilities(
        context: Context,
        mode: String,
        audioAttributes: AudioAttributes,
    ): AudioCapabilities {
        val normalized = normalizeMode(mode)
        if (normalized == MODE_OFF) {
            return AudioCapabilities.DEFAULT_AUDIO_CAPABILITIES
        }
        val deviceCaps = AudioCapabilities.getCapabilities(context, audioAttributes, null)
        if (normalized == MODE_ALL) {
            return deviceCaps
        }
        val allowed = if (normalized == MODE_DOLBY_ONLY) DOLBY_ENCODINGS else DTS_ENCODINGS
        val supported = ArrayList<Int>(allowed.size + 1)
        supported.add(AndroidAudioFormat.ENCODING_PCM_16BIT)
        for (enc in allowed) {
            if (deviceCaps.supportsEncoding(enc)) {
                supported.add(enc)
            }
        }
        @Suppress("DEPRECATION")
        return AudioCapabilities(supported.toIntArray(), deviceCaps.maxChannelCount)
    }

    fun buildAudioOffloadPreferences(
        mode: String,
        hasPcmProcessing: Boolean,
    ): TrackSelectionParameters.AudioOffloadPreferences {
        val builder = TrackSelectionParameters.AudioOffloadPreferences.Builder()
        if (isPassthroughEnabled(mode) && !hasPcmProcessing) {
            builder
                .setAudioOffloadMode(
                    TrackSelectionParameters.AudioOffloadPreferences.AUDIO_OFFLOAD_MODE_ENABLED,
                )
                .setIsGaplessSupportRequired(false)
                .setIsSpeedChangeSupportRequired(false)
        } else {
            builder.setAudioOffloadMode(
                TrackSelectionParameters.AudioOffloadPreferences.AUDIO_OFFLOAD_MODE_DISABLED,
            )
        }
        return builder.build()
    }
}

/**
 * Configures Media3's bundled [ChannelMixingAudioProcessor] + [ChannelMixingMatrix]
 * for Fira Player's video track channel modes (`auto`, `stereoDownmix`, `surround51`,
 * `mono`, `leftOnly`, `rightOnly`, `reverseStereo`) with zero extra Gradle deps.
 *
 * All standard channel counts `1..8` receive explicit matrices so ExoPlayer's
 * `DefaultAudioSink` never fails with `UnhandledAudioFormatException`, while
 * `auto` and `surround51` install identity matrices that Media3 bypasses at zero cost.
 */
@OptIn(UnstableApi::class)
internal object FiraMedia3ChannelModeHelper {
    const val MODE_AUTO = "auto"
    const val MODE_STEREO_DOWNMIX = "stereoDownmix"
    const val MODE_SURROUND_51 = "surround51"
    const val MODE_MONO = "mono"
    const val MODE_LEFT_ONLY = "leftOnly"
    const val MODE_RIGHT_ONLY = "rightOnly"
    const val MODE_REVERSE_STEREO = "reverseStereo"

    private const val MAX_SUPPORTED_CHANNELS = 8

    fun normalizeMode(raw: String?): String = when (raw?.trim()?.lowercase()) {
        "stereodownmix", "stereo_downmix", "stereo" -> MODE_STEREO_DOWNMIX
        "surround51", "surround_51", "5.1" -> MODE_SURROUND_51
        "mono" -> MODE_MONO
        "leftonly", "left_only", "left" -> MODE_LEFT_ONLY
        "rightonly", "right_only", "right" -> MODE_RIGHT_ONLY
        "reversestereo", "reverse_stereo", "swap" -> MODE_REVERSE_STEREO
        else -> MODE_AUTO
    }

    /**
     * Returns `true` when [mode] performs PCM channel mixing (meaning compressed
     * HDMI/eARC offload should be disabled while this mode is active).
     */
    fun requiresPcmChannelMixing(mode: String?): Boolean = when (normalizeMode(mode)) {
        MODE_AUTO, MODE_SURROUND_51 -> false
        else -> true
    }

    /**
     * Builds a row-major [ChannelMixingMatrix] where
     * `coefficients[inputChannel * outputChannelCount + outputChannel]` is the gain
     * routing `inputChannel` into `outputChannel`.
     */
    fun buildMatrix(mode: String?, inputChannelCount: Int): ChannelMixingMatrix {
        val inCh = inputChannelCount.coerceIn(1, MAX_SUPPORTED_CHANNELS)
        return when (normalizeMode(mode)) {
            MODE_AUTO, MODE_SURROUND_51 -> identityMatrix(inCh)
            MODE_STEREO_DOWNMIX -> stereoDownmixMatrix(inCh)
            MODE_MONO -> monoMatrix(inCh)
            MODE_LEFT_ONLY -> singleChannelToStereoMatrix(inCh, sourceChannel = 0)
            MODE_RIGHT_ONLY -> singleChannelToStereoMatrix(
                inCh,
                sourceChannel = if (inCh >= 2) 1 else 0,
            )
            MODE_REVERSE_STEREO -> reverseStereoMatrix(inCh)
            else -> identityMatrix(inCh)
        }
    }

    /**
     * Populates a legacy [ChannelMixingAudioProcessor] with matrices for channel counts `1..8`.
     */
    fun configureProcessor(
        processor: ChannelMixingAudioProcessor,
        mode: String?,
    ) {
        val normalized = normalizeMode(mode)
        for (channels in 1..MAX_SUPPORTED_CHANNELS) {
            processor.putChannelMixingMatrix(buildMatrix(normalized, channels))
        }
    }

    /**
     * Atomically updates a live [FiraLiveChannelMixingAudioProcessor] for [mode].
     * Returns `true` when the output channel count changed and sink reconfiguration is needed.
     */
    fun configureProcessor(
        processor: FiraLiveChannelMixingAudioProcessor,
        mode: String?,
    ): Boolean = processor.setChannelMode(mode)

    /**
     * Creates a thread-safe live [FiraLiveChannelMixingAudioProcessor] pre-configured for [mode]
     * ready to register with `DefaultAudioSink.Builder.setAudioProcessors(...)`.
     */
    fun createChannelMixingProcessor(
        mode: String? = MODE_AUTO,
    ): FiraLiveChannelMixingAudioProcessor = FiraLiveChannelMixingAudioProcessor(mode)

    /**
     * Builds Media3 [PlaybackParameters] honoring speed pitch preservation:
     * `pitch = 1.0f` when [pitchCorrection] is enabled, or `pitch = speed`
     * (natural tape/vinyl pitch shift) when disabled.
     */
    fun buildPlaybackParameters(
        speed: Float,
        pitchCorrection: Boolean,
    ): PlaybackParameters {
        val clampedSpeed = if (speed.isFinite()) speed.coerceIn(0.2f, 4.0f) else 1.0f
        val pitch = if (pitchCorrection) 1.0f else clampedSpeed
        return PlaybackParameters(clampedSpeed, pitch)
    }

    private fun identityMatrix(channels: Int): ChannelMixingMatrix {
        val coeffs = FloatArray(channels * channels)
        for (c in 0 until channels) {
            coeffs[c * channels + c] = 1f
        }
        return ChannelMixingMatrix(channels, channels, coeffs)
    }

    private fun stereoDownmixMatrix(inCh: Int): ChannelMixingMatrix {
        if (inCh <= 2) return identityMatrix(inCh)
        val outCh = 2
        val coeffs = FloatArray(inCh * outCh)
        when (inCh) {
            6 -> {
                // 5.1 (L=0, R=1, C=2, LFE=3, Ls=4, Rs=5) -> 2.0 normalized ITU-R BS.775 ratios.
                coeffs[0 * outCh + 0] = 0.414f
                coeffs[1 * outCh + 1] = 0.414f
                coeffs[2 * outCh + 0] = 0.293f
                coeffs[2 * outCh + 1] = 0.293f
                coeffs[4 * outCh + 0] = 0.293f
                coeffs[5 * outCh + 1] = 0.293f
            }
            8 -> {
                // 7.1 (L=0, R=1, C=2, LFE=3, Ls=4, Rs=5, Lrs=6, Rrs=7) -> 2.0.
                coeffs[0 * outCh + 0] = 0.34f
                coeffs[1 * outCh + 1] = 0.34f
                coeffs[2 * outCh + 0] = 0.24f
                coeffs[2 * outCh + 1] = 0.24f
                coeffs[4 * outCh + 0] = 0.21f
                coeffs[5 * outCh + 1] = 0.21f
                coeffs[6 * outCh + 0] = 0.21f
                coeffs[7 * outCh + 1] = 0.21f
            }
            else -> {
                // Generic multichannel downmix: even channels -> Left, odd -> Right, center -> both.
                val leftCount = (inCh + 1) / 2
                val rightCount = inCh / 2
                val leftWeight = 1f / leftCount.coerceAtLeast(1)
                val rightWeight = 1f / rightCount.coerceAtLeast(1)
                for (c in 0 until inCh) {
                    if (c == 2 && inCh >= 3) {
                        coeffs[c * outCh + 0] = 0.5f * leftWeight
                        coeffs[c * outCh + 1] = 0.5f * rightWeight
                    } else if (c % 2 == 0) {
                        coeffs[c * outCh + 0] = leftWeight
                    } else {
                        coeffs[c * outCh + 1] = rightWeight
                    }
                }
            }
        }
        return ChannelMixingMatrix(inCh, outCh, coeffs)
    }

    private fun monoMatrix(inCh: Int): ChannelMixingMatrix {
        if (inCh == 1) return identityMatrix(1)
        val outCh = 2
        val coeffs = FloatArray(inCh * outCh)
        when (inCh) {
            2 -> {
                // Dual-mono stereo: outL = outR = 0.5*L + 0.5*R.
                coeffs[0] = 0.5f
                coeffs[1] = 0.5f
                coeffs[2] = 0.5f
                coeffs[3] = 0.5f
            }
            6 -> {
                // 5.1 -> dual-mono stereo preserving center dialogue (excluding LFE).
                val weights = floatArrayOf(0.21f, 0.21f, 0.30f, 0f, 0.14f, 0.14f)
                for (c in 0 until 6) {
                    coeffs[c * outCh + 0] = weights[c]
                    coeffs[c * outCh + 1] = weights[c]
                }
            }
            8 -> {
                // 7.1 -> dual-mono stereo preserving center dialogue (excluding LFE).
                val weights = floatArrayOf(0.16f, 0.16f, 0.24f, 0f, 0.11f, 0.11f, 0.11f, 0.11f)
                for (c in 0 until 8) {
                    coeffs[c * outCh + 0] = weights[c]
                    coeffs[c * outCh + 1] = weights[c]
                }
            }
            else -> {
                val w = 1f / inCh.toFloat()
                for (c in 0 until inCh) {
                    coeffs[c * outCh + 0] = w
                    coeffs[c * outCh + 1] = w
                }
            }
        }
        return ChannelMixingMatrix(inCh, outCh, coeffs)
    }

    private fun singleChannelToStereoMatrix(
        inCh: Int,
        sourceChannel: Int,
    ): ChannelMixingMatrix {
        if (inCh == 1) return identityMatrix(1)
        val outCh = 2
        val coeffs = FloatArray(inCh * outCh)
        val src = sourceChannel.coerceIn(0, inCh - 1)
        // Route chosen input channel equally to both stereo ears (L=0, R=1).
        coeffs[src * outCh + 0] = 1f
        coeffs[src * outCh + 1] = 1f
        return ChannelMixingMatrix(inCh, outCh, coeffs)
    }

    private fun reverseStereoMatrix(inCh: Int): ChannelMixingMatrix {
        if (inCh == 1) return identityMatrix(1)
        val coeffs = FloatArray(inCh * inCh)
        for (c in 0 until inCh) {
            val target = when {
                c == 0 -> 1
                c == 1 -> 0
                inCh >= 6 && c == 4 -> 5
                inCh >= 6 && c == 5 -> 4
                inCh >= 8 && c == 6 -> 7
                inCh >= 8 && c == 7 -> 6
                else -> c
            }
            coeffs[c * inCh + target] = 1f
        }
        return ChannelMixingMatrix(inCh, inCh, coeffs)
    }
}

/**
 * Thread-safe Media3 [BaseAudioProcessor] that applies live channel-mode mixing
 * (`auto`, `stereoDownmix`, `surround51`, `mono`, `leftOnly`, `rightOnly`, `reverseStereo`)
 * immediately during playback without racing Media3's unsynchronized `SparseArray`.
 *
 * Updates publish an immutable precomputed [ModeSnapshot] via `@Volatile` so the
 * audio render thread never locks or allocates on `queueInput`.
 */
@OptIn(UnstableApi::class)
internal class FiraLiveChannelMixingAudioProcessor(
    initialMode: String? = FiraMedia3ChannelModeHelper.MODE_AUTO,
) : BaseAudioProcessor() {

    private class ModeSnapshot(
        val mode: String,
        val matricesByInputChannels: Array<ChannelMixingMatrix>,
    ) {
        fun matrixFor(inputChannels: Int): ChannelMixingMatrix {
            val idx = inputChannels.coerceIn(1, matricesByInputChannels.size) - 1
            return matricesByInputChannels[idx]
        }
    }

    companion object {
        private const val MAX_CHANNELS = 8

        private fun buildSnapshot(rawMode: String?): ModeSnapshot {
            val normalized = FiraMedia3ChannelModeHelper.normalizeMode(rawMode)
            val matrices = Array(MAX_CHANNELS) { idx ->
                FiraMedia3ChannelModeHelper.buildMatrix(normalized, idx + 1)
            }
            return ModeSnapshot(normalized, matrices)
        }
    }

    @Volatile
    private var snapshot: ModeSnapshot = buildSnapshot(initialMode)

    @Volatile
    private var configuredInputChannels: Int = 0

    @Volatile
    private var configuredOutputChannels: Int = 0

    private var frameScratchIn = FloatArray(MAX_CHANNELS)
    private var frameScratchOut = FloatArray(MAX_CHANNELS)

    /**
     * Atomically updates the active channel mode. Returns `true` if the configured
     * output channel count changed (e.g., 5.1 6ch <-> 2ch downmix) so the caller can
     * trigger an audio sink reconfigure; returns `false` when the new routing takes
     * effect immediately on the very next PCM buffer with zero interruption.
     */
    fun setChannelMode(rawMode: String?): Boolean {
        val next = buildSnapshot(rawMode)
        snapshot = next
        val inCh = configuredInputChannels
        val outCh = configuredOutputChannels
        if (inCh <= 0 || outCh <= 0) return false
        return next.matrixFor(inCh).outputChannelCount != outCh
    }

    fun getChannelMode(): String = snapshot.mode

    fun getConfiguredOutputChannels(): Int = configuredOutputChannels

    override fun isActive(): Boolean = inputAudioFormat != AudioFormat.NOT_SET

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        val enc = inputAudioFormat.encoding
        if ((enc != C.ENCODING_PCM_16BIT && enc != C.ENCODING_PCM_FLOAT) ||
            inputAudioFormat.sampleRate <= 0 ||
            inputAudioFormat.channelCount !in 1..MAX_CHANNELS
        ) {
            configuredInputChannels = 0
            configuredOutputChannels = 0
            return AudioFormat.NOT_SET
        }
        val inCh = inputAudioFormat.channelCount
        val outCh = snapshot.matrixFor(inCh).outputChannelCount
        configuredInputChannels = inCh
        configuredOutputChannels = outCh
        return AudioFormat(inputAudioFormat.sampleRate, outCh, enc)
    }

    override fun onReset() {
        configuredInputChannels = 0
        configuredOutputChannels = 0
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining <= 0) return

        val inCh = inputAudioFormat.channelCount
        val outCh = outputAudioFormat.channelCount
        val enc = inputAudioFormat.encoding
        if (inCh <= 0 || outCh <= 0) {
            inputBuffer.position(inputBuffer.limit())
            return
        }

        val current = snapshot
        val desiredMatrix = current.matrixFor(inCh)
        // If a transient buffer arrives before DefaultAudioSink completes channel-count
        // reconfiguration (e.g. 2ch downmix -> 6ch surround), fold down safely instead of
        // silently dropping center/LFE/surround channels 2..N.
        val matrix = if (desiredMatrix.outputChannelCount > outCh) {
            when (outCh) {
                1 -> FiraMedia3ChannelModeHelper.buildMatrix(FiraMedia3ChannelModeHelper.MODE_MONO, inCh)
                2 -> FiraMedia3ChannelModeHelper.buildMatrix(FiraMedia3ChannelModeHelper.MODE_STEREO_DOWNMIX, inCh)
                else -> desiredMatrix
            }
        } else {
            desiredMatrix
        }

        // Zero-cost pass-through when identity routing matches the configured output channels.
        if (matrix.isIdentity && inCh == outCh) {
            val out = replaceOutputBuffer(remaining)
            out.put(inputBuffer)
            out.flip()
            return
        }

        val bytesPerSample = if (enc == C.ENCODING_PCM_FLOAT) 4 else 2
        val inFrameBytes = inCh * bytesPerSample
        val frameCount = remaining / inFrameBytes
        if (frameCount <= 0) return

        val outBuffer = replaceOutputBuffer(frameCount * outCh * bytesPerSample)
            .order(ByteOrder.nativeOrder())
        val inBuf = inputBuffer.order(ByteOrder.nativeOrder())
        val effectiveMatrixOutCh = min(matrix.outputChannelCount, outCh)
        val inSamples = frameScratchIn
        val outSamples = frameScratchOut

        if (enc == C.ENCODING_PCM_16BIT) {
            for (frame in 0 until frameCount) {
                for (c in 0 until inCh) {
                    inSamples[c] = inBuf.short.toFloat()
                }
                for (o in 0 until outCh) {
                    outSamples[o] = 0f
                }
                for (c in 0 until inCh) {
                    val sample = inSamples[c]
                    for (o in 0 until effectiveMatrixOutCh) {
                        outSamples[o] += sample * matrix.getMixingCoefficient(c, o)
                    }
                }
                for (o in 0 until outCh) {
                    val clamped = outSamples[o]
                        .roundToInt()
                        .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                        .toShort()
                    outBuffer.putShort(clamped)
                }
            }
        } else {
            for (frame in 0 until frameCount) {
                for (c in 0 until inCh) {
                    inSamples[c] = inBuf.float
                }
                for (o in 0 until outCh) {
                    outSamples[o] = 0f
                }
                for (c in 0 until inCh) {
                    val sample = inSamples[c]
                    for (o in 0 until effectiveMatrixOutCh) {
                        outSamples[o] += sample * matrix.getMixingCoefficient(c, o)
                    }
                }
                for (o in 0 until outCh) {
                    outBuffer.putFloat(outSamples[o].coerceIn(-1.0f, 1.0f))
                }
            }
        }
        outBuffer.flip()
    }
}

/**
 * Manages official Android AudioFX processors attached to ExoPlayer's `audioSessionId`:
 * - [LoudnessEnhancer]: software volume boost above 100% (`100%..200%`).
 * - [DynamicsProcessing] (API 28+): Night Mode 3-band DRC compression + 2.5 kHz Dialogue
 *   Boost Pre-EQ + anti-clipping Limiter. Gracefully no-ops on API < 28.
 */
internal class FiraMedia3AudioEffects {

    companion object {
        private const val TAG = "FiraMedia3AudioFX"
        private const val MAX_LOUDNESS_GAIN_MB = 1200
        private const val DEFAULT_CHANNEL_COUNT = 2
        private const val MIN_CHANNEL_COUNT = 1
        private const val MAX_CHANNEL_COUNT = 8
        private const val PRE_EQ_BANDS = 5
        private const val MBC_BANDS = 3
    }

    private var loudnessEnhancer: LoudnessEnhancer? = null
    private var loudnessSessionId: Int = C.AUDIO_SESSION_ID_UNSET

    private var dynamicsProcessing: DynamicsProcessing? = null
    private var dynamicsSessionId: Int = C.AUDIO_SESSION_ID_UNSET
    private var dynamicsChannelCount: Int = 0

    fun update(
        audioSessionId: Int,
        volumeGain: Float,
        nightModeDrc: Boolean,
        voiceBoost: Boolean,
        channelCount: Int = DEFAULT_CHANNEL_COUNT,
    ) {
        updateLoudnessEnhancer(audioSessionId, volumeGain)
        updateDynamicsProcessing(audioSessionId, nightModeDrc, voiceBoost, channelCount)
    }

    private fun updateLoudnessEnhancer(audioSessionId: Int, volumeGain: Float) {
        val gain = volumeGain.coerceIn(0f, 2f)
        if (gain <= 1.001f) {
            loudnessEnhancer?.let { enhancer ->
                try {
                    enhancer.setTargetGain(0)
                    enhancer.enabled = false
                } catch (_: Throwable) {
                    releaseLoudnessEnhancer()
                }
            }
            return
        }
        if (audioSessionId == C.AUDIO_SESSION_ID_UNSET || audioSessionId <= 0) {
            return
        }
        try {
            val enhancer = if (loudnessEnhancer != null && loudnessSessionId == audioSessionId) {
                loudnessEnhancer
            } else {
                releaseLoudnessEnhancer()
                LoudnessEnhancer(audioSessionId).also {
                    loudnessEnhancer = it
                    loudnessSessionId = audioSessionId
                }
            }
            if (enhancer != null) {
                // Perceptual loudness boost in millibels: 1.0x -> 0 mB, 1.5x -> ~528 mB, 2.0x -> ~903 mB.
                val targetGainMb = (3000.0 * log10(gain.toDouble()))
                    .roundToInt()
                    .coerceIn(0, MAX_LOUDNESS_GAIN_MB)
                enhancer.setTargetGain(targetGainMb)
                enhancer.enabled = true
            }
        } catch (t: Throwable) {
            Log.w(TAG, "LoudnessEnhancer attach/gain failed (session=$audioSessionId)", t)
            releaseLoudnessEnhancer()
        }
    }

    private fun updateDynamicsProcessing(
        audioSessionId: Int,
        nightModeDrc: Boolean,
        voiceBoost: Boolean,
        channelCount: Int,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            return
        }
        if (!nightModeDrc && !voiceBoost) {
            releaseDynamicsProcessing()
            return
        }
        if (audioSessionId == C.AUDIO_SESSION_ID_UNSET || audioSessionId <= 0) {
            return
        }
        val safeChannels = channelCount.coerceIn(MIN_CHANNEL_COUNT, MAX_CHANNEL_COUNT)
        applyDynamicsProcessingApi28(audioSessionId, nightModeDrc, voiceBoost, safeChannels)
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun createDynamicsProcessingInstance(
        audioSessionId: Int,
        channelCount: Int,
    ): Pair<DynamicsProcessing, Int> {
        fun buildForChannels(ch: Int): DynamicsProcessing {
            val cfg = DynamicsProcessing.Config.Builder(
                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                ch,
                /* preEqInUse = */ true,
                /* preEqBandCount = */ PRE_EQ_BANDS,
                /* mbcInUse = */ true,
                /* mbcBandCount = */ MBC_BANDS,
                /* postEqInUse = */ false,
                /* postEqBandCount = */ 0,
                /* limiterInUse = */ true,
            ).build()
            return DynamicsProcessing(0, audioSessionId, cfg)
        }
        return try {
            buildForChannels(channelCount) to channelCount
        } catch (t: Throwable) {
            if (channelCount != DEFAULT_CHANNEL_COUNT) {
                Log.w(
                    TAG,
                    "DynamicsProcessing ${channelCount}ch unsupported by HAL; falling back to ${DEFAULT_CHANNEL_COUNT}ch",
                    t,
                )
                buildForChannels(DEFAULT_CHANNEL_COUNT) to DEFAULT_CHANNEL_COUNT
            } else {
                throw t
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun applyDynamicsProcessingApi28(
        audioSessionId: Int,
        nightModeDrc: Boolean,
        voiceBoost: Boolean,
        channelCount: Int,
    ) {
        try {
            val dp = if (dynamicsProcessing != null &&
                dynamicsSessionId == audioSessionId &&
                dynamicsChannelCount == channelCount
            ) {
                dynamicsProcessing!!
            } else {
                releaseDynamicsProcessing()
                val (created, effectiveCh) = createDynamicsProcessingInstance(audioSessionId, channelCount)
                dynamicsProcessing = created
                dynamicsSessionId = audioSessionId
                dynamicsChannelCount = effectiveCh
                created
            }

            // Pre-EQ (5 bands): 2.5 kHz Dialogue Boost + sub-bass rumble trim.
            val preEq = DynamicsProcessing.Eq(true, voiceBoost, PRE_EQ_BANDS)
            val eqCutoffs = floatArrayOf(250f, 800f, 2500f, 5000f, 12000f)
            val eqGains = if (voiceBoost) {
                floatArrayOf(-2.0f, 0.5f, 5.0f, 3.5f, 0.0f)
            } else {
                floatArrayOf(0f, 0f, 0f, 0f, 0f)
            }
            for (i in 0 until PRE_EQ_BANDS) {
                preEq.setBand(i, DynamicsProcessing.EqBand(voiceBoost, eqCutoffs[i], eqGains[i]))
            }
            dp.setPreEqAllChannelsTo(preEq)

            // 3-band Multiband Compressor: Night Mode DRC tames explosions & lifts quiet dialogue.
            val mbc = DynamicsProcessing.Mbc(true, nightModeDrc || voiceBoost, MBC_BANDS)
            if (nightModeDrc) {
                mbc.setBand(
                    0,
                    DynamicsProcessing.MbcBand(
                        /* enabled = */ true,
                        /* cutoffFrequency = */ 250f,
                        /* attackTime = */ 5f,
                        /* releaseTime = */ 120f,
                        /* ratio = */ 4.5f,
                        /* threshold = */ -26f,
                        /* kneeWidth = */ 6f,
                        /* noiseGateThreshold = */ -90f,
                        /* expanderRatio = */ 1f,
                        /* preGain = */ 0f,
                        /* postGain = */ 3.0f,
                    ),
                )
                mbc.setBand(
                    1,
                    DynamicsProcessing.MbcBand(
                        /* enabled = */ true,
                        /* cutoffFrequency = */ 4000f,
                        /* attackTime = */ 4f,
                        /* releaseTime = */ 100f,
                        /* ratio = */ 3.5f,
                        /* threshold = */ -24f,
                        /* kneeWidth = */ 6f,
                        /* noiseGateThreshold = */ -90f,
                        /* expanderRatio = */ 1f,
                        /* preGain = */ 2.0f,
                        /* postGain = */ 5.0f,
                    ),
                )
                mbc.setBand(
                    2,
                    DynamicsProcessing.MbcBand(
                        /* enabled = */ true,
                        /* cutoffFrequency = */ 20000f,
                        /* attackTime = */ 3f,
                        /* releaseTime = */ 90f,
                        /* ratio = */ 3.5f,
                        /* threshold = */ -22f,
                        /* kneeWidth = */ 6f,
                        /* noiseGateThreshold = */ -90f,
                        /* expanderRatio = */ 1f,
                        /* preGain = */ 0f,
                        /* postGain = */ 2.0f,
                    ),
                )
            } else {
                // Gentle dialogue-focused leveling when only voiceBoost is enabled.
                mbc.setBand(
                    0,
                    DynamicsProcessing.MbcBand(false, 250f, 10f, 100f, 1f, -12f, 4f, -90f, 1f, 0f, 0f),
                )
                mbc.setBand(
                    1,
                    DynamicsProcessing.MbcBand(true, 4000f, 5f, 80f, 2.2f, -20f, 6f, -90f, 1f, 0f, 2.0f),
                )
                mbc.setBand(
                    2,
                    DynamicsProcessing.MbcBand(false, 20000f, 10f, 100f, 1f, -12f, 4f, -90f, 1f, 0f, 0f),
                )
            }
            dp.setMbcAllChannelsTo(mbc)

            // Output Limiter prevents digital clipping after DRC/Dialogue Boost makeup gain.
            val limiter = DynamicsProcessing.Limiter(
                /* inUse = */ true,
                /* enabled = */ true,
                /* linkGroup = */ 0,
                /* attackTime = */ 2f,
                /* releaseTime = */ 60f,
                /* ratio = */ 10f,
                /* threshold = */ -1.5f,
                /* postGain = */ 0f,
            )
            dp.setLimiterAllChannelsTo(limiter)
            dp.enabled = true
        } catch (t: Throwable) {
            Log.w(TAG, "DynamicsProcessing configure failed (session=$audioSessionId)", t)
            releaseDynamicsProcessing()
        }
    }

    fun release() {
        releaseLoudnessEnhancer()
        releaseDynamicsProcessing()
    }

    private fun releaseLoudnessEnhancer() {
        val enhancer = loudnessEnhancer
        loudnessEnhancer = null
        loudnessSessionId = C.AUDIO_SESSION_ID_UNSET
        if (enhancer != null) {
            try {
                enhancer.enabled = false
                enhancer.release()
            } catch (_: Throwable) {
            }
        }
    }

    private fun releaseDynamicsProcessing() {
        val dp = dynamicsProcessing
        dynamicsProcessing = null
        dynamicsSessionId = C.AUDIO_SESSION_ID_UNSET
        dynamicsChannelCount = 0
        if (dp != null) {
            try {
                dp.enabled = false
                dp.release()
            } catch (_: Throwable) {
            }
        }
    }
}
