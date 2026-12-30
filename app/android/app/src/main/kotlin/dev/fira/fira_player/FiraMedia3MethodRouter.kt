// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.os.Handler
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Parsed MethodChannel arguments for `dev.fira.player/media3#open`.
 */
internal data class FiraMedia3OpenRequest(
    val rawUri: String,
    val headers: Map<String, String>,
    val startPositionMs: Long,
    val autoPlay: Boolean,
    val externalSubtitles: List<Map<String, Any?>>,
    val cacheEnabled: Boolean,
    val cacheMaxBytes: Long,
    val allowInsecureTls: Boolean,
    val audioPassthroughMode: String?,
    val selectedExternalSubUri: String?,
    val initialAudioIndex: Int?,
    val initialSubtitleIndex: Int?,
    val initialAudioIdentity: Media3TrackIdentityHint?,
    val initialSubtitleIdentity: Media3TrackIdentityHint?,
) {
    companion object {
        fun fromMethodCall(call: MethodCall): FiraMedia3OpenRequest {
            val uri = call.argument<String>("uri")?.trim().orEmpty()
            @Suppress("UNCHECKED_CAST")
            val headers = (call.argument<Map<String, Any?>>("headers") ?: emptyMap())
                .mapNotNull { (k, v) -> v?.toString()?.let { k to it } }
                .toMap()
            @Suppress("UNCHECKED_CAST")
            val externalSubs = call.argument<List<Map<String, Any?>>>("externalSubtitles") ?: emptyList()
            return FiraMedia3OpenRequest(
                rawUri = uri,
                headers = headers,
                startPositionMs = (call.argument<Number>("startPositionMs")?.toLong()) ?: 0L,
                autoPlay = call.argument<Boolean>("autoPlay") ?: true,
                externalSubtitles = externalSubs,
                cacheEnabled = call.argument<Boolean>("cacheEnabled") ?: false,
                cacheMaxBytes = (call.argument<Number>("cacheMaxBytes")?.toLong()) ?: 0L,
                allowInsecureTls = call.argument<Boolean>("allowInsecureTls") ?: false,
                audioPassthroughMode = call.argument<String>("audioPassthroughMode"),
                selectedExternalSubUri = call.argument<String>("selectedExternalSubUri")
                    ?.trim()?.takeIf { it.isNotEmpty() },
                initialAudioIndex = call.argument<Number>("initialAudioIndex")?.toInt(),
                initialSubtitleIndex = call.argument<Number>("initialSubtitleIndex")?.toInt(),
                initialAudioIdentity = Media3TrackIdentityHint.fromMap(
                    call.argument<Map<*, *>>("initialAudioIdentity"),
                ),
                initialSubtitleIdentity = Media3TrackIdentityHint.fromMap(
                    call.argument<Map<*, *>>("initialSubtitleIdentity"),
                ),
            )
        }
    }
}

/**
 * Dispatches `MethodChannel('dev.fira.player/media3')` calls onto the main
 * looper and delegates execution to [FiraMedia3Controller].
 */
@OptIn(UnstableApi::class)
internal class FiraMedia3MethodRouter(
    private val mainHandler: Handler,
    private val controller: FiraMedia3Controller,
) {
    fun dispatch(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> {
                val passthroughMode = call.argument<String>("audioPassthroughMode")
                mainHandler.post { result.success(controller.initializeFromChannel(passthroughMode)) }
            }

            "open" -> {
                val req = FiraMedia3OpenRequest.fromMethodCall(call)
                mainHandler.post { result.success(controller.openFromChannel(req)) }
            }

            "play" -> mainHandler.post {
                controller.playFromChannel()
                result.success(true)
            }

            "pause" -> mainHandler.post {
                controller.pauseFromChannel()
                result.success(true)
            }

            "seek" -> {
                val posMs = (call.argument<Number>("positionMs")?.toLong()) ?: 0L
                mainHandler.post {
                    controller.seekFromChannel(posMs)
                    result.success(true)
                }
            }

            "setRate" -> {
                val speed = (call.argument<Number>("speed")?.toFloat())?.coerceIn(0.25f, 4.0f) ?: 1.0f
                mainHandler.post {
                    controller.setRateFromChannel(speed)
                    result.success(true)
                }
            }

            "setAudioChannelMode" -> {
                val mode = call.argument<String>("mode")
                mainHandler.post {
                    controller.setAudioChannelModeFromChannel(mode)
                    result.success(true)
                }
            }

            "setAudioPitchCorrection" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                mainHandler.post {
                    controller.setAudioPitchCorrectionFromChannel(enabled)
                    result.success(true)
                }
            }

            "setVolume" -> {
                val vol = (call.argument<Number>("volume")?.toFloat())?.coerceIn(0f, 2f) ?: 1f
                mainHandler.post {
                    controller.setVolumeFromChannel(vol)
                    result.success(true)
                }
            }

            "setAudioEnhance" -> {
                val drc = call.argument<Boolean>("nightModeDrc") ?: false
                val voiceBoost = call.argument<Boolean>("voiceBoost") ?: false
                val gainPercent = call.argument<Number>("gainPercent")?.toFloat()
                mainHandler.post {
                    controller.setAudioEnhanceFromChannel(drc, voiceBoost, gainPercent)
                    result.success(true)
                }
            }

            "setAudioPassthroughMode" -> {
                val mode = call.argument<String>("mode")
                mainHandler.post {
                    controller.setAudioPassthroughModeFromChannel(mode)
                    result.success(true)
                }
            }

            "setAudioDelayMs" -> {
                val delayMs = (call.argument<Number>("delayMs")?.toInt()) ?: 0
                mainHandler.post {
                    controller.setAudioDelayMsFromChannel(delayMs)
                    result.success(true)
                }
            }

            "setSubtitleDelayMs" -> {
                val delayMs = (call.argument<Number>("delayMs")?.toInt()) ?: 0
                mainHandler.post {
                    controller.setSubtitleDelayMsFromChannel(delayMs)
                    result.success(true)
                }
            }

            "seekToRelativeSubtitleCue" -> {
                val delta = (call.argument<Number>("delta")?.toInt()) ?: 0
                mainHandler.post { result.success(controller.seekToRelativeSubtitleCueFromChannel(delta)) }
            }

            "stepFrame" -> {
                val forward = call.argument<Boolean>("forward") ?: true
                mainHandler.post {
                    controller.stepFrameFromChannel(forward)
                    result.success(true)
                }
            }

            "setBoxFit" -> {
                val mode = (call.argument<Number>("mode")?.toInt()) ?: 0
                mainHandler.post {
                    controller.setBoxFitFromChannel(mode)
                    result.success(true)
                }
            }

            "setAspectRatio" -> {
                val preset = call.argument<String>("preset")?.trim()?.lowercase().orEmpty()
                val ratio = call.argument<Number>("ratio")?.toFloat()
                mainHandler.post {
                    controller.setAspectRatioFromChannel(preset, ratio)
                    result.success(true)
                }
            }

            "setVideoZoom" -> {
                val scale = (call.argument<Number>("scale")?.toFloat())
                    ?.takeIf { it.isFinite() }?.coerceIn(0.5f, 3.0f) ?: 1.0f
                mainHandler.post {
                    controller.setVideoZoomFromChannel(scale)
                    result.success(true)
                }
            }

            "setVideoMirror" -> {
                val horizontal = call.argument<Boolean>("horizontal") ?: false
                val vertical = call.argument<Boolean>("vertical") ?: false
                mainHandler.post {
                    controller.setVideoMirrorFromChannel(horizontal, vertical)
                    result.success(true)
                }
            }

            "setVideoPan" -> {
                val panX = (call.argument<Number>("panX")?.toFloat())
                    ?.takeIf { it.isFinite() }?.coerceIn(-1f, 1f) ?: 0f
                val panY = (call.argument<Number>("panY")?.toFloat())
                    ?.takeIf { it.isFinite() }?.coerceIn(-1f, 1f) ?: 0f
                mainHandler.post {
                    controller.setVideoPanFromChannel(panX, panY)
                    result.success(true)
                }
            }

            "getCapabilities" -> mainHandler.post {
                result.success(controller.getCapabilitiesFromChannel())
            }

            "captureScreenshot" -> mainHandler.post {
                controller.captureScreenshotFromChannel(result)
            }

            "selectAudioTrack" -> {
                val id = call.argument<String>("id")?.trim().orEmpty()
                val hints = Media3TrackIdentityHint.fromMethodCall(call)
                mainHandler.post {
                    result.success(controller.selectAudioTrackFromChannel(id, hints))
                }
            }

            "selectSubtitleTrack" -> {
                val id = call.argument<String>("id")?.trim().orEmpty()
                val uri = call.argument<String>("uri")?.trim().orEmpty()
                val title = call.argument<String>("title")
                val language = call.argument<String>("language")
                val format = call.argument<String>("format")
                val hints = Media3TrackIdentityHint.fromMethodCall(call)
                mainHandler.post {
                    result.success(
                        controller.selectSubtitleTrackFromChannel(id, uri, title, language, format, hints),
                    )
                }
            }

            "setExternalSubtitle" -> {
                val uri = call.argument<String>("uri")?.trim().orEmpty()
                val title = call.argument<String>("title")
                val language = call.argument<String>("language")
                val format = call.argument<String>("format")
                mainHandler.post {
                    result.success(controller.setExternalSubtitleFromChannel(uri, title, language, format))
                }
            }

            "setSubtitleStyle" -> {
                mainHandler.post {
                    controller.setSubtitleStyleFromChannel(call)
                    result.success(true)
                }
            }

            "setVisible" -> {
                val visible = call.argument<Boolean>("visible") ?: true
                mainHandler.post {
                    controller.setVisibleFromChannel(visible)
                    result.success(true)
                }
            }

            "dispose" -> mainHandler.post {
                controller.dispose()
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }
}
