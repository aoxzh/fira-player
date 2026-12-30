// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Typeface
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.util.TypedValue
import android.view.Display
import android.view.PixelCopy
import android.view.SurfaceView
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

internal data class FiraMedia3SubtitleStyleSpec(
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

/**
 * Encapsulates Media3 video presentation concerns: subtitle styling, BoxFit &
 * aspect ratio geometry, zoom/mirror/pan transforms, capabilities reporting,
 * PixelCopy screenshots, HDR/color-mode classification, and telemetry snapshot
 * construction.
 */
@OptIn(UnstableApi::class)
internal class FiraMedia3VideoPresentation(
    private val activity: Activity,
    private val mainHandler: Handler,
) {
    companion object {
        private val DV_DECODER_TOKEN_RE = Regex(
            """(^|[._-])(dv|dolby|dovi)($|[._-])""",
            RegexOption.IGNORE_CASE,
        )
    }

    var lastSubtitleStyle: FiraMedia3SubtitleStyleSpec = FiraMedia3SubtitleStyleSpec()
    var naturalVideoAspectRatio: Float? = null
    var aspectRatioOverride: Float? = null
    var videoZoomScale: Float = 1.0f
    var videoMirrorHorizontal: Boolean = false
    var videoMirrorVertical: Boolean = false
    var videoPanX: Float = 0f
    var videoPanY: Float = 0f

    fun resetGeometry() {
        naturalVideoAspectRatio = null
        aspectRatioOverride = null
        videoZoomScale = 1.0f
        videoMirrorHorizontal = false
        videoMirrorVertical = false
        videoPanX = 0f
        videoPanY = 0f
    }

    fun parseSubtitleStyleArgs(call: MethodCall): FiraMedia3SubtitleStyleSpec {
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

        return FiraMedia3SubtitleStyleSpec(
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

    fun applySubtitleStyle(subtitleView: SubtitleView?, spec: FiraMedia3SubtitleStyleSpec) {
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

    fun applyBoxFit(aspectContainer: AspectRatioFrameLayout?, mode: Int) {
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
        applyVideoGeometry(arfl)
    }

    fun applyAspectRatio(
        aspectContainer: AspectRatioFrameLayout?,
        preset: String,
        explicitRatio: Float?,
    ) {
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

    fun applyVideoGeometry(aspectContainer: AspectRatioFrameLayout?) {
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

    fun onVideoSizeChanged(aspectContainer: AspectRatioFrameLayout?, videoSize: VideoSize) {
        if (videoSize.width <= 0 || videoSize.height <= 0) return
        val aspect = (videoSize.width * videoSize.pixelWidthHeightRatio) / videoSize.height.toFloat()
        if (aspect.isFinite() && aspect > 0f) {
            naturalVideoAspectRatio = aspect
            aspectContainer?.setAspectRatio(aspectRatioOverride ?: aspect)
        }
    }

    fun buildCapabilitiesMap(): Map<String, Boolean> = mapOf(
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

    fun resolveWindowColorModeForFormat(format: Format?): FiraWindowColorMode {
        if (format == null) return FiraWindowColorMode.DEFAULT
        val mime = format.sampleMimeType?.lowercase().orEmpty()
        val codecs = format.codecs?.lowercase().orEmpty()
        val isDolbyVision = mime == MimeTypes.VIDEO_DOLBY_VISION ||
            codecs.startsWith("dvh1") ||
            codecs.startsWith("dvhe") ||
            codecs.startsWith("dav1") ||
            codecs.startsWith("dvav")
        if (isDolbyVision || ColorInfo.isTransferHdr(format.colorInfo)) {
            return FiraWindowColorMode.HDR
        }
        if (format.colorInfo?.colorSpace == C.COLOR_SPACE_BT2020) {
            return FiraWindowColorMode.WIDE_COLOR_GAMUT
        }
        return FiraWindowColorMode.DEFAULT
    }

    fun captureScreenshot(
        surfaceView: SurfaceView?,
        surfaceDetached: Boolean,
        videoSize: VideoSize?,
        latestVideoInputFormat: Format?,
        executorProvider: () -> ExecutorService,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            result.error("UNSUPPORTED_API", "PixelCopy requires Android 7.0 (API 24)+", null)
            return
        }
        val holderSurface = surfaceView?.holder?.surface
        if (surfaceView == null || holderSurface == null || !holderSurface.isValid || surfaceDetached) {
            result.error("SURFACE_NOT_READY", "Video surface is not ready for screenshot capture", null)
            return
        }
        if (latestVideoInputFormat?.drmInitData != null) {
            result.error("DRM_PROTECTED", "Cannot capture screenshots of DRM-protected video", null)
            return
        }

        var width = surfaceView.width.takeIf { it > 0 } ?: (videoSize?.width ?: 0)
        var height = surfaceView.height.takeIf { it > 0 } ?: (videoSize?.height ?: 0)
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
                surfaceView,
                bitmap,
                { copyResult ->
                    if (copyResult == PixelCopy.SUCCESS) {
                        try {
                            executorProvider().execute {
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
                            if (!bitmap.isRecycled) bitmap.recycle()
                            replyError("PNG_ENCODE_FAILED", t.message ?: "Screenshot executor unavailable")
                        }
                    } else {
                        if (!bitmap.isRecycled) bitmap.recycle()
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

    fun buildTelemetryEventPayload(
        generation: Int,
        videoFormat: Format?,
        audioFormat: Format?,
        currentVideoDecoderName: String?,
        currentAudioDecoderName: String?,
        droppedFramesTotal: Int,
        latestVideoInputFormat: Format?,
        latestBandwidthBitrateBps: Double?,
        latestNetworkSpeedBytesPerSec: Double?,
        meterBitrate: Double?,
        bufferedAheadSec: Double,
    ): Map<String, Any?> {
        val vf = videoFormat ?: latestVideoInputFormat
        val af = audioFormat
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

        val liveBitrateBps = vf?.bitrate?.takeIf { it > 0 }?.toDouble()
            ?: latestVideoInputFormat?.bitrate?.takeIf { it > 0 }?.toDouble()
            ?: latestBandwidthBitrateBps
            ?: meterBitrate
        val cacheSpeedBytesPerSec = latestNetworkSpeedBytesPerSec
            ?: meterBitrate?.div(8.0)
            ?: latestBandwidthBitrateBps?.div(8.0)

        return mapOf(
            "type" to "telemetry",
            "generation" to generation,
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
            "isNativeHdrOutput" to (isHdr && !isDv && displaySupportsHdr(colorInfo?.colorTransfer)),
            "transfer" to transfer,
            "primaries" to primaries,
            "colorMatrix" to if (isDv) "dolbyvision" else primaries,
        )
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
        val parts = codecs.split('.')
        if (parts.size >= 2 && (parts[0] == "dvh1" || parts[0] == "dvhe" || parts[0] == "dav1" || parts[0] == "dvav")) {
            return parts[1].toIntOrNull()
        }
        return null
    }
}
