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
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioCapabilities
import kotlin.math.log10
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
 * Manages official Android AudioFX processors attached to ExoPlayer's `audioSessionId`:
 * - [LoudnessEnhancer]: software volume boost above 100% (`100%..200%`).
 * - [DynamicsProcessing] (API 28+): Night Mode 3-band DRC compression + 2.5 kHz Dialogue
 *   Boost Pre-EQ + anti-clipping Limiter. Gracefully no-ops on API < 28.
 */
internal class FiraMedia3AudioEffects {

    companion object {
        private const val TAG = "FiraMedia3AudioFX"
        private const val MAX_LOUDNESS_GAIN_MB = 1200
        private const val CHANNEL_COUNT = 2
        private const val PRE_EQ_BANDS = 5
        private const val MBC_BANDS = 3
    }

    private var loudnessEnhancer: LoudnessEnhancer? = null
    private var loudnessSessionId: Int = C.AUDIO_SESSION_ID_UNSET

    private var dynamicsProcessing: DynamicsProcessing? = null
    private var dynamicsSessionId: Int = C.AUDIO_SESSION_ID_UNSET

    fun update(
        audioSessionId: Int,
        volumeGain: Float,
        nightModeDrc: Boolean,
        voiceBoost: Boolean,
    ) {
        updateLoudnessEnhancer(audioSessionId, volumeGain)
        updateDynamicsProcessing(audioSessionId, nightModeDrc, voiceBoost)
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
        applyDynamicsProcessingApi28(audioSessionId, nightModeDrc, voiceBoost)
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun applyDynamicsProcessingApi28(
        audioSessionId: Int,
        nightModeDrc: Boolean,
        voiceBoost: Boolean,
    ) {
        try {
            val dp = if (dynamicsProcessing != null && dynamicsSessionId == audioSessionId) {
                dynamicsProcessing!!
            } else {
                releaseDynamicsProcessing()
                val cfg = DynamicsProcessing.Config.Builder(
                    DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                    CHANNEL_COUNT,
                    /* preEqInUse = */ true,
                    /* preEqBandCount = */ PRE_EQ_BANDS,
                    /* mbcInUse = */ true,
                    /* mbcBandCount = */ MBC_BANDS,
                    /* postEqInUse = */ false,
                    /* postEqBandCount = */ 0,
                    /* limiterInUse = */ true,
                ).build()
                DynamicsProcessing(0, audioSessionId, cfg).also {
                    dynamicsProcessing = it
                    dynamicsSessionId = audioSessionId
                }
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
        if (dp != null) {
            try {
                dp.enabled = false
                dp.release()
            } catch (_: Throwable) {
            }
        }
    }
}
