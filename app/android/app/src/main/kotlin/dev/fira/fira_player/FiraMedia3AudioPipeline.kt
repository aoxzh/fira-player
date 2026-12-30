// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.app.Activity
import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter

/**
 * Owns Media3 ExoPlayer factory configuration, AudioSink / passthrough /
 * PCM channel-mixing / delay processors, volume + LoudnessEnhancer /
 * DynamicsProcessing effects, and audio offload policy updates.
 */
@OptIn(UnstableApi::class)
internal class FiraMedia3AudioPipeline(
    private val activity: Activity,
    private val sourceBuilder: FiraMedia3SourceBuilder,
) {
    var requestedVolumeGain: Float = 1.0f
    var nightModeDrcEnabled: Boolean = false
    var voiceBoostEnabled: Boolean = false
    var audioPassthroughMode: String = FiraMedia3PassthroughHelper.MODE_OFF
    var sinkBuiltPassthroughMode: String = FiraMedia3PassthroughHelper.MODE_OFF
        private set
    var audioChannelMode: String = FiraMedia3ChannelModeHelper.MODE_AUTO
    var audioPitchCorrection: Boolean = true
    var currentPlaybackSpeed: Float = 1.0f

    private val audioEffects = FiraMedia3AudioEffects()
    private val audioDelayProcessor = FiraAudioDelayProcessor()
    private val channelMixingProcessor = FiraMedia3ChannelModeHelper.createChannelMixingProcessor()

    fun hasActivePcmAudioProcessing(): Boolean =
        audioDelayProcessor.hasNonZeroDelay() ||
            FiraMedia3ChannelModeHelper.requiresPcmChannelMixing(audioChannelMode) ||
            nightModeDrcEnabled ||
            voiceBoostEnabled ||
            requestedVolumeGain > 1.001f

    fun buildPlaybackParameters(): PlaybackParameters =
        FiraMedia3ChannelModeHelper.buildPlaybackParameters(
            currentPlaybackSpeed,
            audioPitchCorrection,
        )

    fun configureChannelMode(rawMode: String?): Boolean {
        audioChannelMode = FiraMedia3ChannelModeHelper.normalizeMode(rawMode)
        return FiraMedia3ChannelModeHelper.configureProcessor(
            channelMixingProcessor,
            audioChannelMode,
        )
    }

    fun setAudioDelayMs(delayMs: Int) {
        audioDelayProcessor.setDelayMs(delayMs)
    }

    fun applyOffloadPreferences(selector: DefaultTrackSelector?) {
        if (selector == null) return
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

    fun applyVolumeAndBoost(player: ExoPlayer?, latestAudioInputFormat: Format?) {
        val exo = player ?: return
        val gain = requestedVolumeGain.coerceIn(0f, 2f)
        exo.volume = gain.coerceIn(0f, 1f)
        audioEffects.update(
            audioSessionId = exo.audioSessionId,
            volumeGain = gain,
            nightModeDrc = nightModeDrcEnabled,
            voiceBoost = voiceBoostEnabled,
            channelCount = resolveActiveAudioChannelCount(exo, latestAudioInputFormat),
        )
    }

    fun createConfiguredExoPlayer(): Triple<ExoPlayer, DefaultTrackSelector, DefaultBandwidthMeter> {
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
                return DefaultAudioSink.Builder(context)
                    .setAudioCapabilities(caps)
                    .setAudioProcessors(arrayOf(audioDelayProcessor, channelMixingProcessor))
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                    .build()
            }
        }
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
            .setEnableDecoderFallback(true)

        val loadControl = sourceBuilder.buildAdaptiveLoadControl()
        val bwMeter = DefaultBandwidthMeter.Builder(activity).build()

        // FiraMediaPlaybackService owns system AudioFocus; pass handleAudioFocus = false
        // so ExoPlayer and FiraMediaPlaybackService do not self-evict each other.
        val exo = ExoPlayer.Builder(activity, renderersFactory)
            .setTrackSelector(selector)
            .setLoadControl(loadControl)
            .setBandwidthMeter(bwMeter)
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ false)
            .build()

        sinkBuiltPassthroughMode = builtPassthroughMode
        return Triple(exo, selector, bwMeter)
    }

    fun releaseEffects() {
        audioEffects.release()
    }

    private fun resolveActiveAudioChannelCount(exo: ExoPlayer, latestAudioInputFormat: Format?): Int {
        val processorOut = channelMixingProcessor.getConfiguredOutputChannels()
        if (processorOut in 1..8) return processorOut
        val exoCh = exo.audioFormat?.channelCount
        if (exoCh != null && exoCh in 1..8) return exoCh
        val latestCh = latestAudioInputFormat?.channelCount
        if (latestCh != null && latestCh in 1..8) return latestCh
        return 2
    }
}
