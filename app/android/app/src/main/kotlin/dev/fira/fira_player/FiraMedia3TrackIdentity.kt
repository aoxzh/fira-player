// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import io.flutter.plugin.common.MethodCall

/**
 * Structured outcome status for Media3 track selection requests.
 */
enum class Media3TrackSelectionStatus(val wireValue: String) {
    SELECTED("selected"),
    TRACK_NOT_FOUND("track_not_found"),
    UNSUPPORTED("unsupported"),
    BACKEND_REJECTED("backend_rejected"),
}

/**
 * Structured result returned over MethodChannel for `selectAudioTrack`,
 * `selectSubtitleTrack`, and `setExternalSubtitle`, and mirrored on
 * EventChannel confirmation events.
 */
data class Media3TrackSelectionResult(
    val status: Media3TrackSelectionStatus,
    val trackId: String? = null,
    val reason: String? = null,
    val generation: Int = 0,
) {
    val ok: Boolean
        get() = status == Media3TrackSelectionStatus.SELECTED

    fun toMethodChannelMap(): Map<String, Any?> = mapOf(
        "ok" to ok,
        "status" to status.wireValue,
        "trackId" to trackId,
        "reason" to reason,
        "generation" to generation,
    )

    fun toConfirmationEventMap(
        trackType: String,
        requestedTrackId: String?,
    ): Map<String, Any?> = mapOf(
        "type" to "trackSelectionConfirmed",
        "trackType" to trackType,
        "ok" to ok,
        "status" to status.wireValue,
        "trackId" to trackId,
        "requestedTrackId" to requestedTrackId,
        "reason" to reason,
        "generation" to generation,
    )
}

/**
 * Optional stable identity hints for cross-backend and reload-safe track
 * matching (Review #6). [fallbackIndex] is ONLY consulted as a last resort when
 * exact ID and stable identity hints do not match any available track.
 */
data class Media3TrackIdentityHint(
    val language: String? = null,
    val codec: String? = null,
    val mimeType: String? = null,
    val title: String? = null,
    val label: String? = null,
    val isForced: Boolean? = null,
    val isDefault: Boolean? = null,
    val channelCount: Int? = null,
    val sampleRate: Int? = null,
    val externalUri: String? = null,
    val fallbackIndex: Int? = null,
) {
    fun hasStableHints(): Boolean =
        !language.isNullOrBlank() ||
            !codec.isNullOrBlank() ||
            !mimeType.isNullOrBlank() ||
            !title.isNullOrBlank() ||
            !label.isNullOrBlank() ||
            isForced != null ||
            isDefault != null ||
            (channelCount != null && channelCount > 0) ||
            (sampleRate != null && sampleRate > 0) ||
            !externalUri.isNullOrBlank()

    companion object {
        fun fromMethodCall(call: MethodCall): Media3TrackIdentityHint = Media3TrackIdentityHint(
            language = call.argument<String>("language")?.trim()?.takeIf { it.isNotEmpty() },
            codec = call.argument<String>("codec")?.trim()?.takeIf { it.isNotEmpty() },
            mimeType = call.argument<String>("mimeType")?.trim()?.takeIf { it.isNotEmpty() },
            title = call.argument<String>("title")?.trim()?.takeIf { it.isNotEmpty() },
            label = call.argument<String>("label")?.trim()?.takeIf { it.isNotEmpty() },
            isForced = call.argument<Boolean>("isForced"),
            isDefault = call.argument<Boolean>("isDefault"),
            channelCount = (call.argument<Number>("channelCount") ?: call.argument<Number>("channels"))?.toInt(),
            sampleRate = call.argument<Number>("sampleRate")?.toInt(),
            externalUri = call.argument<String>("externalUri")?.trim()?.takeIf { it.isNotEmpty() },
            fallbackIndex = call.argument<Number>("fallbackIndex")?.toInt(),
        )

        fun fromMap(map: Map<*, *>?): Media3TrackIdentityHint? {
            if (map == null || map.isEmpty()) return null
            fun str(key: String): String? = map[key]?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            fun bool(key: String): Boolean? = map[key] as? Boolean
            fun num(key: String): Int? = (map[key] as? Number)?.toInt()
            val hint = Media3TrackIdentityHint(
                language = str("language"),
                codec = str("codec"),
                mimeType = str("mimeType"),
                title = str("title"),
                label = str("label"),
                isForced = bool("isForced"),
                isDefault = bool("isDefault"),
                channelCount = num("channelCount") ?: num("channels"),
                sampleRate = num("sampleRate"),
                externalUri = str("externalUri") ?: str("uri"),
                fallbackIndex = num("fallbackIndex"),
            )
            return if (hint.hasStableHints() || hint.fallbackIndex != null) hint else null
        }
    }
}

/**
 * Pure-Kotlin snapshot of a Media3 track carrying all rich stable identity
 * fields emitted to Dart and used by deterministic track matching.
 */
data class Media3TrackDescriptor(
    val wireId: String,
    val formatId: String?,
    val groupIndex: Int,
    val trackIndex: Int,
    val title: String?,
    val label: String?,
    val language: String?,
    val codec: String?,
    val mimeType: String?,
    val isDefault: Boolean,
    val isForced: Boolean,
    val channelCount: Int? = null,
    val sampleRate: Int? = null,
    val bitrate: Int? = null,
    val width: Int? = null,
    val height: Int? = null,
    val fps: Double? = null,
    val externalUri: String? = null,
    val selected: Boolean = false,
    val supported: Boolean = true,
) {
    fun toVideoEventMap(): Map<String, Any?> = mapOf(
        "id" to wireId,
        "formatId" to formatId,
        "title" to title,
        "label" to label,
        "language" to language,
        "codec" to codec,
        "mimeType" to mimeType,
        "isDefault" to isDefault,
        "isForced" to isForced,
        "width" to width,
        "height" to height,
        "fps" to fps,
        "selected" to selected,
        "supported" to supported,
        "groupIndex" to groupIndex,
        "trackIndex" to trackIndex,
    )

    fun toAudioEventMap(): Map<String, Any?> = mapOf(
        "id" to wireId,
        "formatId" to formatId,
        "title" to title,
        "label" to label,
        "language" to language,
        "codec" to codec,
        "mimeType" to mimeType,
        "isDefault" to isDefault,
        "isForced" to isForced,
        "channels" to channelCount,
        "channelCount" to channelCount,
        "sampleRate" to sampleRate,
        "bitrate" to bitrate,
        "selected" to selected,
        "supported" to supported,
        "groupIndex" to groupIndex,
        "trackIndex" to trackIndex,
    )

    fun toSubtitleEventMap(): Map<String, Any?> = mapOf(
        "id" to wireId,
        "formatId" to formatId,
        "title" to title,
        "label" to label,
        "language" to language,
        "codec" to codec,
        "mimeType" to mimeType,
        "isDefault" to isDefault,
        "isForced" to isForced,
        "selected" to selected,
        "supported" to supported,
        "externalUri" to externalUri,
        "groupIndex" to groupIndex,
        "trackIndex" to trackIndex,
    )
}

internal data class Media3ExternalSubtitleSpec(
    val id: String,
    val uri: String,
    val title: String?,
    val language: String?,
    val mimeType: String,
)

/**
 * Pure-Kotlin deterministic track identity matcher supporting exact ID,
 * external URI, weighted stable identity metadata, and last-resort index
 * fallback.
 */
internal object Media3TrackIdentityMatcher {
    private const val MIN_IDENTITY_SCORE = 15

    private val ISO639_2_TO_1 = mapOf(
        "eng" to "en",
        "zho" to "zh", "chi" to "zh", "cmn" to "zh", "yue" to "zh",
        "jpn" to "ja",
        "kor" to "ko",
        "fra" to "fr", "fre" to "fr",
        "deu" to "de", "ger" to "de",
        "spa" to "es",
        "ita" to "it",
        "por" to "pt",
        "rus" to "ru",
        "ara" to "ar",
        "hin" to "hi",
        "tha" to "th",
        "vie" to "vi",
        "ind" to "id",
        "msa" to "ms", "may" to "ms",
        "nld" to "nl", "dut" to "nl",
        "pol" to "pl",
        "tur" to "tr",
        "ukr" to "uk",
        "ces" to "cs", "cze" to "cs",
        "swe" to "sv",
        "nor" to "no", "nob" to "no", "nno" to "no",
        "dan" to "da",
        "fin" to "fi",
        "heb" to "he",
        "ell" to "el", "gre" to "el",
        "hun" to "hu",
        "ron" to "ro", "rum" to "ro",
        "bul" to "bg",
        "hrv" to "hr",
        "srp" to "sr",
        "slk" to "sk", "slo" to "sk",
        "slv" to "sl",
        "tam" to "ta",
        "tel" to "te",
        "ben" to "bn",
        "fil" to "tl", "tgl" to "tl",
        "fas" to "fa", "per" to "fa",
    )

    sealed class Outcome {
        data class Matched(
            val descriptor: Media3TrackDescriptor,
            val reason: String,
        ) : Outcome()

        data class NotFound(val reason: String) : Outcome()
    }

    fun match(
        requestedId: String,
        hints: Media3TrackIdentityHint,
        candidates: List<Media3TrackDescriptor>,
    ): Outcome {
        if (candidates.isEmpty()) {
            return Outcome.NotFound("No tracks available in current Media3 snapshot")
        }

        val cleanId = requestedId.trim()
        if (cleanId.isNotEmpty()) {
            candidates.firstOrNull { it.wireId == cleanId }?.let {
                return Outcome.Matched(it, "matched_by_id")
            }
            candidates.firstOrNull { !it.formatId.isNullOrEmpty() && it.formatId == cleanId }?.let {
                return Outcome.Matched(it, "matched_by_format_id")
            }
        }

        val hintExtUri = hints.externalUri?.trim()?.takeIf { it.isNotEmpty() }
        if (hintExtUri != null) {
            candidates.firstOrNull { it.externalUri?.equals(hintExtUri, ignoreCase = true) == true }?.let {
                return Outcome.Matched(it, "matched_by_external_uri")
            }
        }

        if (hints.hasStableHints()) {
            var bestCandidate: Media3TrackDescriptor? = null
            var bestScore = Int.MIN_VALUE
            for ((index, candidate) in candidates.withIndex()) {
                val score = scoreCandidate(candidate, hints, index)
                if (score > bestScore) {
                    bestScore = score
                    bestCandidate = candidate
                }
            }
            if (bestCandidate != null && bestScore >= MIN_IDENTITY_SCORE) {
                return Outcome.Matched(bestCandidate, "matched_by_identity")
            }
        }

        val fallbackIdx = hints.fallbackIndex
        if (fallbackIdx != null && fallbackIdx in candidates.indices) {
            return Outcome.Matched(candidates[fallbackIdx], "matched_by_fallback_index")
        }

        return Outcome.NotFound(
            "Track not found (id='${cleanId.ifEmpty { "<none>" }}', fallbackIndex=$fallbackIdx, available=${candidates.size})",
        )
    }

    internal fun scoreCandidate(
        candidate: Media3TrackDescriptor,
        hints: Media3TrackIdentityHint,
        selectableIndex: Int,
    ): Int {
        var score = 0

        val hintUri = hints.externalUri?.trim()?.takeIf { it.isNotEmpty() }
        if (hintUri != null) {
            if (candidate.externalUri?.equals(hintUri, ignoreCase = true) == true) {
                score += 1000
            } else if (!candidate.externalUri.isNullOrBlank()) {
                score -= 40
            }
        }

        val hintLang = normalizeLanguage(hints.language)
        if (hintLang != null) {
            val candLang = normalizeLanguage(candidate.language)
            score += when {
                candLang == null -> -10
                candLang == hintLang -> 40
                primaryLanguageSubtag(candLang) == primaryLanguageSubtag(hintLang) -> 25
                else -> -60
            }
        }

        val hintTitle = normalizeText(hints.label ?: hints.title)
        if (hintTitle != null) {
            val candLabel = normalizeText(candidate.label)
            val candTitle = normalizeText(candidate.title)
            score += when {
                candLabel == hintTitle || candTitle == hintTitle -> 35
                (candLabel != null && (candLabel.contains(hintTitle) || hintTitle.contains(candLabel))) ||
                    (candTitle != null && (candTitle.contains(hintTitle) || hintTitle.contains(candTitle))) -> 15
                else -> -10
            }
        }

        val hintCodec = normalizeCodecFamily(hints.codec ?: hints.mimeType)
        if (hintCodec != null) {
            val candCodec = normalizeCodecFamily(candidate.codec ?: candidate.mimeType)
            val candMimeCodec = normalizeCodecFamily(candidate.mimeType)
            score += when {
                candCodec == hintCodec || candMimeCodec == hintCodec -> 20
                candCodec != null -> -10
                else -> 0
            }
        }

        val hintMime = normalizeText(hints.mimeType)
        if (hintMime != null) {
            val candMime = normalizeText(candidate.mimeType)
            if (candMime == hintMime) {
                score += 15
            }
        }

        if (hints.isForced != null) {
            score += when {
                candidate.isForced == hints.isForced -> 15
                hints.isForced -> -40
                else -> -15
            }
        }

        if (hints.isDefault != null) {
            score += if (candidate.isDefault == hints.isDefault) 10 else -5
        }

        val hintChannels = hints.channelCount?.takeIf { it > 0 }
        if (hintChannels != null) {
            val candChannels = candidate.channelCount?.takeIf { it > 0 }
            score += when {
                candChannels == hintChannels -> 15
                candChannels != null -> -8
                else -> 0
            }
        }

        val hintSampleRate = hints.sampleRate?.takeIf { it > 0 }
        if (hintSampleRate != null && candidate.sampleRate == hintSampleRate) {
            score += 5
        }

        if (hints.fallbackIndex != null && hints.fallbackIndex == selectableIndex) {
            score += 1
        }

        return score
    }

    internal fun normalizeLanguage(raw: String?): String? {
        val cleaned = raw?.trim()?.lowercase()?.replace('_', '-') ?: return null
        if (cleaned.isEmpty() || cleaned == "und" || cleaned == "unknown") return null
        val parts = cleaned.split('-').filter { it.isNotEmpty() }
        if (parts.isEmpty()) return null
        val primary = ISO639_2_TO_1[parts[0]] ?: parts[0]
        return if (parts.size == 1) primary else (listOf(primary) + parts.drop(1)).joinToString("-")
    }

    private fun primaryLanguageSubtag(normalized: String): String = normalized.substringBefore('-')

    private fun normalizeText(raw: String?): String? =
        raw?.trim()?.lowercase()?.replace(Regex("""\s+"""), " ")?.takeIf { it.isNotEmpty() }

    internal fun normalizeCodecFamily(raw: String?): String? {
        val token = raw?.trim()?.lowercase() ?: return null
        if (token.isEmpty()) return null
        return when {
            token.contains("eac3") || token.contains("ec-3") || token.contains("e-ac-3") -> "eac3"
            token.contains("ac-3") || token.contains("ac3") -> "ac3"
            token.contains("truehd") || token.contains("true-hd") || token.contains("mlp") -> "truehd"
            token.contains("dts") -> "dts"
            token.contains("aac") || token.contains("mp4a") -> "aac"
            token.contains("flac") -> "flac"
            token.contains("opus") -> "opus"
            token.contains("vorbis") -> "vorbis"
            token.contains("mp3") || token == "audio/mpeg" -> "mp3"
            token.contains("pcm") || token == "audio/raw" -> "pcm"
            token.contains("subrip") || token.endsWith("srt") -> "srt"
            token.contains("webvtt") || token.contains("vtt") -> "vtt"
            token.contains("ssa") || token.contains("ass") -> "ass"
            token.contains("ttml") || token.contains("dfxp") -> "ttml"
            token.contains("pgs") -> "pgs"
            token.contains("vobsub") || token.contains("dvdsub") || token.contains("dvd_subtitle") -> "vobsub"
            token.contains("dvbsub") -> "dvbsubs"
            token.contains("tx3g") || token.contains("mov_text") -> "tx3g"
            else -> token
        }
    }

    fun isUnsupportedBitmapSubtitle(uri: String, formatHint: String?): Boolean {
        val hint = formatHint?.trim()?.lowercase()?.removePrefix(".").orEmpty()
        if (hint in setOf("sup", "pgs", "hdmv_pgs", "idx", "vobsub", "dvdsub", "dvd_subtitle")) {
            return true
        }
        val lowerPath = uri.substringBefore('?').substringBefore('#').lowercase()
        return lowerPath.endsWith(".sup") || lowerPath.endsWith(".idx")
    }
}
