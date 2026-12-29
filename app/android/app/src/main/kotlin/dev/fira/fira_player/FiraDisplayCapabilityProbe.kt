package dev.fira.fira_player

import android.app.Activity
import android.content.Context
import android.hardware.display.DisplayManager
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import android.view.Display
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Probes real Android hardware capabilities for playback backend selection & audio setup:
 * 1. Display HDR/Dolby Vision support via [Display.getHdrCapabilities] and API 34+
 *    [Display.Mode.getSupportedHdrTypes] (falling back across connected displays if needed).
 * 2. Hardware/10-bit video decoders via [MediaCodecList] (`video/dolby-vision`,
 *    10-bit HEVC, 10-bit AV1, and 10-bit VP9).
 * 3. Digital audio passthrough encodings (HDMI / ARC / eARC / SPDIF) via
 *    [AudioManager.getDevices] (`AC3`, `EAC3`, `EAC3-JOC`, `DTS`, `DTS-HD`, `TrueHD`,
 *    `AC4`, `DTS:X`, `Dolby MAT`).
 */
class FiraDisplayCapabilityProbe(
    private val activity: Activity,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "FiraDisplayCapProbe"
        const val METHOD_CHANNEL = "dev.fira.player/display_capabilities"

        // Explicit Display.HdrCapabilities constants for SDK-safe checks across API 24-36+.
        private const val HDR_TYPE_DOLBY_VISION = 1
        private const val HDR_TYPE_HDR10 = 2
        private const val HDR_TYPE_HLG = 3
        private const val HDR_TYPE_HDR10_PLUS = 4

        // Explicit MediaCodecInfo.CodecProfileLevel constants for API 24+ compilation safety.
        private const val HEVC_PROFILE_MAIN10 = 0x02
        private const val HEVC_PROFILE_MAIN10_HDR10 = 0x1000
        private const val HEVC_PROFILE_MAIN10_HDR10_PLUS = 0x2000
        private const val AV1_PROFILE_MAIN10 = 0x02
        private const val AV1_PROFILE_MAIN10_HDR10 = 0x1000
        private const val AV1_PROFILE_MAIN10_HDR10_PLUS = 0x2000
        private const val VP9_PROFILE_2 = 0x04
        private const val VP9_PROFILE_2_HDR = 0x1000
        private const val VP9_PROFILE_2_HDR10_PLUS = 0x4000

        // Explicit AudioFormat.ENCODING_* constants for API 24-36+ safety.
        private const val ENCODING_AC3 = AudioFormat.ENCODING_AC3 // 5
        private const val ENCODING_E_AC3 = AudioFormat.ENCODING_E_AC3 // 6
        private const val ENCODING_DTS = AudioFormat.ENCODING_DTS // 7
        private const val ENCODING_DTS_HD = AudioFormat.ENCODING_DTS_HD // 8
        private const val ENCODING_DOLBY_TRUEHD = 14 // API 25+
        private const val ENCODING_AC4 = 17 // API 28+
        private const val ENCODING_E_AC3_JOC = 18 // API 28+
        private const val ENCODING_DOLBY_MAT = 19 // API 28+
        private const val ENCODING_DTS_UHD = 27 // API 31+ (DTS:X P1)
        private const val ENCODING_DTS_HD_MA = 29 // API 34+
        private const val ENCODING_DTS_UHD_P2 = 30 // API 34+ (DTS:X P2)

        private const val DEVICE_TYPE_HDMI_EARC = 29 // API 31+

        private const val MIME_DOLBY_VISION = "video/dolby-vision"
        private const val MIME_AV1 = "video/av01"
        private const val MIME_VP9 = "video/x-vnd.on2.vp9"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probeCapabilities" -> {
                try {
                    result.success(probeCapabilities())
                } catch (t: Throwable) {
                    Log.w(TAG, "probeCapabilities failed", t)
                    result.success(emptyFallbackPayload())
                }
            }
            else -> result.notImplemented()
        }
    }

    fun probeCapabilities(): Map<String, Any?> {
        val displayProbe = probeDisplayHdr()
        val codecProbe = probeVideoDecoders()
        val audioProbe = probeAudioPassthrough()

        return mapOf(
            "probed" to true,
            "sdkInt" to Build.VERSION.SDK_INT,
            "displaySupportsDolbyVision" to displayProbe.supportsDolbyVision,
            "displaySupportsHdr10" to displayProbe.supportsHdr10,
            "displaySupportsHlg" to displayProbe.supportsHlg,
            "displaySupportsHdr10Plus" to displayProbe.supportsHdr10Plus,
            "displaySupportsHdr" to displayProbe.supportsAnyHdr,
            "maxLuminanceNits" to displayProbe.maxLuminanceNits,
            "hasDolbyVisionDecoder" to codecProbe.hasDolbyVisionDecoder,
            "hasHardwareDolbyVisionDecoder" to codecProbe.hasHardwareDolbyVisionDecoder,
            // Android's generic video/dolby-vision MIME capability does not
            // identify RFC 6381 profiles or prove RPU reshaping. Keep these
            // sets empty until a device-specific profile probe is verified.
            "dolbyVisionProfiles" to emptyList<Int>(),
            "hardwareDolbyVisionProfiles" to emptyList<Int>(),
            "hasHevc10BitDecoder" to codecProbe.hasHevc10BitDecoder,
            "hasAv110BitDecoder" to codecProbe.hasAv110BitDecoder,
            "hasVp910BitDecoder" to codecProbe.hasVp910BitDecoder,
            "dolbyVisionDecoders" to codecProbe.dolbyVisionDecoders,
            "passthroughEncodings" to audioProbe.encodings.toList().sorted(),
            "hasHdmiOrDigitalOutput" to audioProbe.hasDigitalOutput,
            "maxPassthroughChannels" to audioProbe.maxChannels,
        )
    }

    private fun emptyFallbackPayload(): Map<String, Any?> = mapOf(
        "probed" to false,
        "sdkInt" to Build.VERSION.SDK_INT,
        "displaySupportsDolbyVision" to false,
        "displaySupportsHdr10" to false,
        "displaySupportsHlg" to false,
        "displaySupportsHdr10Plus" to false,
        "displaySupportsHdr" to false,
        "maxLuminanceNits" to 0.0,
        "hasDolbyVisionDecoder" to false,
        "hasHardwareDolbyVisionDecoder" to false,
        "dolbyVisionProfiles" to emptyList<Int>(),
        "hardwareDolbyVisionProfiles" to emptyList<Int>(),
        "hasHevc10BitDecoder" to false,
        "hasAv110BitDecoder" to false,
        "hasVp910BitDecoder" to false,
        "dolbyVisionDecoders" to emptyList<String>(),
        "passthroughEncodings" to emptyList<String>(),
        "hasHdmiOrDigitalOutput" to false,
        "maxPassthroughChannels" to 0,
    )

    private data class DisplayHdrResult(
        val supportsDolbyVision: Boolean,
        val supportsHdr10: Boolean,
        val supportsHlg: Boolean,
        val supportsHdr10Plus: Boolean,
        val maxLuminanceNits: Double,
    ) {
        val supportsAnyHdr: Boolean
            get() = supportsDolbyVision || supportsHdr10 || supportsHlg || supportsHdr10Plus
    }

    private fun resolveActiveDisplay(): Display? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                activity.display?.let { return it }
            } catch (_: Throwable) {
            }
        }
        try {
            val dm = activity.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
            dm?.getDisplay(Display.DEFAULT_DISPLAY)?.let { return it }
        } catch (_: Throwable) {
        }
        @Suppress("DEPRECATION")
        return try {
            activity.windowManager?.defaultDisplay
        } catch (_: Throwable) {
            null
        }
    }

    private fun probeDisplayHdr(): DisplayHdrResult {
        val hdrTypes = LinkedHashSet<Int>()
        var maxLuminance = 0.0

        val displays = LinkedHashSet<Display>()
        resolveActiveDisplay()?.let { displays.add(it) }
        try {
            val dm = activity.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
            if (displays.isEmpty() && dm != null) {
                displays.addAll(dm.displays)
            }
        } catch (_: Throwable) {
        }

        for (display in displays) {
            // API 34+ (Android 14+): inspect Display.Mode.getSupportedHdrTypes() on active & supported modes.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                try {
                    display.mode?.supportedHdrTypes?.forEach { hdrTypes.add(it) }
                } catch (_: Throwable) {
                }
                try {
                    val activeMode = display.mode
                    for (mode in display.supportedModes) {
                        if (activeMode == null ||
                            (mode.physicalWidth == activeMode.physicalWidth &&
                                mode.physicalHeight == activeMode.physicalHeight)
                        ) {
                            mode.supportedHdrTypes.forEach { hdrTypes.add(it) }
                        }
                    }
                } catch (_: Throwable) {
                }
            }

            // API 24+: inspect Display.getHdrCapabilities() for supported types & peak luminance.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                try {
                    @Suppress("DEPRECATION")
                    val caps = display.hdrCapabilities
                    if (caps != null) {
                        @Suppress("DEPRECATION")
                        caps.supportedHdrTypes.forEach { hdrTypes.add(it) }
                        val maxNits = caps.desiredMaxLuminance
                        if (maxNits.isFinite() && maxNits > maxLuminance) {
                            maxLuminance = maxNits.toDouble()
                        }
                    }
                } catch (_: Throwable) {
                }
            }
        }

        return DisplayHdrResult(
            supportsDolbyVision = hdrTypes.contains(HDR_TYPE_DOLBY_VISION),
            supportsHdr10 = hdrTypes.contains(HDR_TYPE_HDR10),
            supportsHlg = hdrTypes.contains(HDR_TYPE_HLG),
            supportsHdr10Plus = hdrTypes.contains(HDR_TYPE_HDR10_PLUS),
            maxLuminanceNits = maxLuminance,
        )
    }

    private data class VideoCodecResult(
        val hasDolbyVisionDecoder: Boolean,
        val hasHardwareDolbyVisionDecoder: Boolean,
        val hasHevc10BitDecoder: Boolean,
        val hasAv110BitDecoder: Boolean,
        val hasVp910BitDecoder: Boolean,
        val dolbyVisionDecoders: List<String>,
    )

    private fun isLikelyHardwareDecoder(info: MediaCodecInfo): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return info.isHardwareAccelerated && !info.isSoftwareOnly
        }
        val lower = info.name.lowercase()
        return !lower.startsWith("omx.google.") &&
            !lower.startsWith("c2.android.") &&
            !lower.startsWith("omx.ffmpeg.") &&
            !lower.contains(".sw.")
    }

    private fun probeVideoDecoders(): VideoCodecResult {
        var hasDv = false
        var hasHwDv = false
        var hasHevc10 = false
        var hasAv110 = false
        var hasVp910 = false
        val dvDecoders = LinkedHashSet<String>()

        try {
            val codecInfos = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            for (info in codecInfos) {
                if (info.isEncoder) continue
                val isHw = isLikelyHardwareDecoder(info)
                for (type in info.supportedTypes) {
                    val mime = type.lowercase()
                    when (mime) {
                        MIME_DOLBY_VISION -> {
                            hasDv = true
                            if (isHw) hasHwDv = true
                            dvDecoders.add(info.name)
                        }
                        MediaFormat.MIMETYPE_VIDEO_HEVC -> {
                            if (!hasHevc10 && isHw && hasMatchingProfile(
                                    info,
                                    type,
                                    HEVC_PROFILE_MAIN10,
                                    HEVC_PROFILE_MAIN10_HDR10,
                                    HEVC_PROFILE_MAIN10_HDR10_PLUS,
                                )
                            ) {
                                hasHevc10 = true
                            }
                        }
                        MIME_AV1 -> {
                            if (!hasAv110 && isHw && hasMatchingProfile(
                                    info,
                                    type,
                                    AV1_PROFILE_MAIN10,
                                    AV1_PROFILE_MAIN10_HDR10,
                                    AV1_PROFILE_MAIN10_HDR10_PLUS,
                                )
                            ) {
                                hasAv110 = true
                            }
                        }
                        MIME_VP9 -> {
                            if (!hasVp910 && isHw && hasMatchingProfile(
                                    info,
                                    type,
                                    VP9_PROFILE_2,
                                    VP9_PROFILE_2_HDR,
                                    VP9_PROFILE_2_HDR10_PLUS,
                                )
                            ) {
                                hasVp910 = true
                            }
                        }
                    }
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "MediaCodecList probe failed", t)
        }

        return VideoCodecResult(
            hasDolbyVisionDecoder = hasDv,
            hasHardwareDolbyVisionDecoder = hasHwDv,
            hasHevc10BitDecoder = hasHevc10,
            hasAv110BitDecoder = hasAv110,
            hasVp910BitDecoder = hasVp910,
            dolbyVisionDecoders = dvDecoders.toList(),
        )
    }

    private fun hasMatchingProfile(
        info: MediaCodecInfo,
        mimeType: String,
        vararg targetProfiles: Int,
    ): Boolean {
        return try {
            val caps = info.getCapabilitiesForType(mimeType) ?: return false
            val levels = caps.profileLevels ?: return false
            levels.any { pl -> targetProfiles.any { target -> pl.profile == target } }
        } catch (_: Throwable) {
            false
        }
    }

    private data class AudioPassthroughResult(
        val encodings: Set<String>,
        val hasDigitalOutput: Boolean,
        val maxChannels: Int,
    )

    private fun probeAudioPassthrough(): AudioPassthroughResult {
        val encodings = LinkedHashSet<String>()
        var hasDigitalOutput = false
        var maxChannels = 0

        try {
            val audioManager = activity.applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                ?: return AudioPassthroughResult(emptySet(), false, 0)
            val devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            for (device in devices) {
                val isDigitalPassthroughDevice = when (device.type) {
                    AudioDeviceInfo.TYPE_HDMI,
                    AudioDeviceInfo.TYPE_HDMI_ARC,
                    AudioDeviceInfo.TYPE_LINE_DIGITAL,
                    DEVICE_TYPE_HDMI_EARC,
                    -> true
                    else -> false
                }
                if (!isDigitalPassthroughDevice) continue
                hasDigitalOutput = true

                val deviceMaxCh = device.channelCounts.maxOrNull() ?: 0
                if (deviceMaxCh > maxChannels) {
                    maxChannels = deviceMaxCh
                }

                for (enc in device.encodings) {
                    mapPassthroughEncoding(enc)?.let { encodings.add(it) }
                }

                // Android 12+ (API 31+): also inspect AudioProfile list for eARC / high-bitrate formats.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    try {
                        for (profile in device.audioProfiles) {
                            mapPassthroughEncoding(profile.format)?.let { encodings.add(it) }
                            val profileCh = profile.channelMasks.maxOfOrNull { mask ->
                                Integer.bitCount(mask)
                            } ?: 0
                            if (profileCh > maxChannels) {
                                maxChannels = profileCh
                            }
                        }
                    } catch (_: Throwable) {
                    }
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "AudioManager passthrough probe failed", t)
        }

        return AudioPassthroughResult(
            encodings = encodings,
            hasDigitalOutput = hasDigitalOutput,
            maxChannels = maxChannels,
        )
    }

    private fun mapPassthroughEncoding(encoding: Int): String? = when (encoding) {
        ENCODING_AC3 -> "ac3"
        ENCODING_E_AC3 -> "eac3"
        ENCODING_E_AC3_JOC -> "eac3_joc"
        ENCODING_DTS -> "dts"
        ENCODING_DTS_HD, ENCODING_DTS_HD_MA -> "dts_hd"
        ENCODING_DOLBY_TRUEHD -> "truehd"
        ENCODING_AC4 -> "ac4"
        ENCODING_DOLBY_MAT -> "dolby_mat"
        ENCODING_DTS_UHD, ENCODING_DTS_UHD_P2 -> "dts_x"
        else -> null
    }
}
