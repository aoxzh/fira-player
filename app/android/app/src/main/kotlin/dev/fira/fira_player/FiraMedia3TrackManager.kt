// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector

/**
 * Manages Media3 track indexing, rich metadata snapshot emission, stable
 * identity track selection with structured [Media3TrackSelectionResult],
 * external subtitle specs, initial track restoration, and `onTracksChanged`
 * selection confirmations.
 */
@OptIn(UnstableApi::class)
internal class FiraMedia3TrackManager(
    private val onEmitEvent: (Map<String, Any?>) -> Unit,
) {
    private data class PendingTrackConfirmation(
        val trackType: String,
        val expectedWireId: String,
        val requestedTrackId: String?,
        val expectedFormatId: String? = null,
        val expectedExternalUri: String? = null,
        val generation: Int,
    )

    private val audioTrackMap = LinkedHashMap<String, Pair<Tracks.Group, Int>>()
    private val subtitleTrackMap = LinkedHashMap<String, Pair<Tracks.Group, Int>>()
    private val audioDescriptors = ArrayList<Media3TrackDescriptor>()
    private val subtitleDescriptors = ArrayList<Media3TrackDescriptor>()

    val externalSubtitles = ArrayList<Media3ExternalSubtitleSpec>()
    private var nextExternalSubtitleOrdinal: Int = 1

    var pendingSelectExternalSubtitleId: String? = null
    private var pendingInitialAudioIndex: Int? = null
    private var pendingInitialSubtitleIndex: Int? = null
    private var pendingInitialAudioIdentity: Media3TrackIdentityHint? = null
    private var pendingInitialSubtitleIdentity: Media3TrackIdentityHint? = null
    private var pendingTrackSnapshotSignature: String? = null
    private var pendingTrackSnapshotStableCount: Int = 0

    private var pendingAudioConfirmation: PendingTrackConfirmation? = null
    private var pendingSubtitleConfirmation: PendingTrackConfirmation? = null

    fun resetForOpen(
        initialAudioIndex: Int?,
        initialSubtitleIndex: Int?,
        initialAudioIdentity: Media3TrackIdentityHint? = null,
        initialSubtitleIdentity: Media3TrackIdentityHint? = null,
    ) {
        audioTrackMap.clear()
        subtitleTrackMap.clear()
        audioDescriptors.clear()
        subtitleDescriptors.clear()
        externalSubtitles.clear()
        nextExternalSubtitleOrdinal = 1
        pendingSelectExternalSubtitleId = null
        pendingInitialAudioIndex = initialAudioIndex?.takeIf { it >= 0 }
        pendingInitialSubtitleIndex = initialSubtitleIndex
        pendingInitialAudioIdentity = initialAudioIdentity
        pendingInitialSubtitleIdentity = initialSubtitleIdentity
        pendingTrackSnapshotSignature = null
        pendingTrackSnapshotStableCount = 0
        pendingAudioConfirmation = null
        pendingSubtitleConfirmation = null
    }

    fun clearAll() {
        resetForOpen(initialAudioIndex = null, initialSubtitleIndex = null)
    }

    fun addExternalSubtitleSpec(
        uri: String,
        title: String?,
        language: String?,
        mimeType: String,
    ): Media3ExternalSubtitleSpec {
        val spec = Media3ExternalSubtitleSpec(
            id = "ext_sub_${nextExternalSubtitleOrdinal++}",
            uri = uri,
            title = title?.takeIf { it.isNotBlank() },
            language = language?.takeIf { it.isNotBlank() },
            mimeType = mimeType,
        )
        externalSubtitles.add(spec)
        return spec
    }

    fun upsertExternalSubtitleSpec(
        uri: String,
        title: String?,
        language: String?,
        mimeType: String,
    ): Pair<Media3ExternalSubtitleSpec, Boolean> {
        val existingIndex = externalSubtitles.indexOfFirst { it.uri.equals(uri, ignoreCase = true) }
        if (existingIndex >= 0) {
            val existing = externalSubtitles[existingIndex]
            val updated = existing.copy(
                title = title?.takeIf { it.isNotBlank() } ?: existing.title,
                language = language?.takeIf { it.isNotBlank() } ?: existing.language,
                mimeType = mimeType,
            )
            externalSubtitles[existingIndex] = updated
            return updated to true
        }
        return addExternalSubtitleSpec(uri, title, language, mimeType) to false
    }

    fun clearPendingInitialSubtitle() {
        pendingInitialSubtitleIndex = null
        pendingInitialSubtitleIdentity = null
    }

    fun recordPendingExternalMountConfirmation(
        spec: Media3ExternalSubtitleSpec,
        generation: Int,
    ) {
        pendingSelectExternalSubtitleId = spec.id
        pendingSubtitleConfirmation = PendingTrackConfirmation(
            trackType = "subtitle",
            expectedWireId = spec.id,
            requestedTrackId = spec.uri,
            expectedFormatId = spec.id,
            expectedExternalUri = spec.uri,
            generation = generation,
        )
    }

    fun selectLoadedExternalSubtitleWithoutReload(
        tracks: Tracks,
        selector: DefaultTrackSelector,
        spec: Media3ExternalSubtitleSpec,
        generation: Int,
    ): Media3TrackSelectionResult? {
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_TEXT) continue
            for (i in 0 until group.length) {
                val fmt = group.getTrackFormat(i)
                if (fmt.id != spec.id) continue
                val wireId = subtitleDescriptors.firstOrNull { it.formatId == spec.id }?.wireId ?: spec.id
                if (!isGroupTrackSupported(group, i)) {
                    return Media3TrackSelectionResult(
                        status = Media3TrackSelectionStatus.UNSUPPORTED,
                        trackId = wireId,
                        reason = "External subtitle format unsupported by Media3 renderer (${fmt.sampleMimeType})",
                        generation = generation,
                    )
                }
                pendingSelectExternalSubtitleId = null
                val alreadySelected = group.isTrackSelected(i)
                selector.setParameters(
                    selector.buildUponParameters()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                        .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                        .addOverride(TrackSelectionOverride(group.mediaTrackGroup, listOf(i))),
                )
                val result = Media3TrackSelectionResult(
                    status = Media3TrackSelectionStatus.SELECTED,
                    trackId = wireId,
                    reason = if (alreadySelected) "already_selected" else "external_selected_without_reload",
                    generation = generation,
                )
                if (alreadySelected) {
                    pendingSubtitleConfirmation = null
                    onEmitEvent(result.toConfirmationEventMap("subtitle", spec.uri))
                } else {
                    pendingSubtitleConfirmation = PendingTrackConfirmation(
                        trackType = "subtitle",
                        expectedWireId = wireId,
                        requestedTrackId = spec.uri,
                        expectedFormatId = spec.id,
                        expectedExternalUri = spec.uri,
                        generation = generation,
                    )
                }
                return result
            }
        }
        return null
    }

    fun selectAudioTrack(
        selector: DefaultTrackSelector?,
        id: String,
        hints: Media3TrackIdentityHint,
        generation: Int,
    ): Media3TrackSelectionResult {
        if (selector == null) {
            return Media3TrackSelectionResult(
                status = Media3TrackSelectionStatus.BACKEND_REJECTED,
                trackId = id.ifEmpty { null },
                reason = "Media3 track selector is not initialized",
                generation = generation,
            )
        }
        pendingInitialAudioIndex = null
        pendingInitialAudioIdentity = null
        return selectTrackInternal(
            selector = selector,
            trackType = C.TRACK_TYPE_AUDIO,
            trackTypeLabel = "audio",
            requestedId = id,
            hints = hints,
            descriptors = audioDescriptors,
            trackMap = audioTrackMap,
            generation = generation,
            setPending = { pendingAudioConfirmation = it },
        )
    }

    fun selectSubtitleTrack(
        selector: DefaultTrackSelector?,
        id: String,
        hints: Media3TrackIdentityHint,
        generation: Int,
    ): Media3TrackSelectionResult {
        if (selector == null) {
            return Media3TrackSelectionResult(
                status = Media3TrackSelectionStatus.BACKEND_REJECTED,
                trackId = id.ifEmpty { null },
                reason = "Media3 track selector is not initialized",
                generation = generation,
            )
        }
        pendingSelectExternalSubtitleId = null
        pendingInitialSubtitleIndex = null
        pendingInitialSubtitleIdentity = null
        return selectTrackInternal(
            selector = selector,
            trackType = C.TRACK_TYPE_TEXT,
            trackTypeLabel = "subtitle",
            requestedId = id,
            hints = hints,
            descriptors = subtitleDescriptors,
            trackMap = subtitleTrackMap,
            generation = generation,
            setPending = { pendingSubtitleConfirmation = it },
        )
    }

    private fun selectTrackInternal(
        selector: DefaultTrackSelector,
        trackType: Int,
        trackTypeLabel: String,
        requestedId: String,
        hints: Media3TrackIdentityHint,
        descriptors: List<Media3TrackDescriptor>,
        trackMap: Map<String, Pair<Tracks.Group, Int>>,
        generation: Int,
        setPending: (PendingTrackConfirmation?) -> Unit,
    ): Media3TrackSelectionResult {
        val cleanId = requestedId.trim()
        return try {
            val builder = selector.buildUponParameters()
            if (cleanId == "no") {
                val alreadyDisabled = selector.parameters.disabledTrackTypes.contains(trackType) &&
                    descriptors.none { it.selected }
                builder.setTrackTypeDisabled(trackType, true)
                    .clearOverridesOfType(trackType)
                selector.setParameters(builder)
                val result = Media3TrackSelectionResult(
                    status = Media3TrackSelectionStatus.SELECTED,
                    trackId = "no",
                    reason = if (alreadyDisabled) "already_selected" else "disabled",
                    generation = generation,
                )
                if (alreadyDisabled) {
                    setPending(null)
                    onEmitEvent(result.toConfirmationEventMap(trackTypeLabel, cleanId))
                } else {
                    setPending(
                        PendingTrackConfirmation(
                            trackType = trackTypeLabel,
                            expectedWireId = "no",
                            requestedTrackId = cleanId,
                            generation = generation,
                        ),
                    )
                }
                return result
            }

            if (cleanId == "auto" || (cleanId.isEmpty() && !hints.hasStableHints() && hints.fallbackIndex == null)) {
                val alreadyAuto = !selector.parameters.disabledTrackTypes.contains(trackType) &&
                    selector.parameters.overrides.values.none { it.type == trackType }
                builder.setTrackTypeDisabled(trackType, false)
                    .clearOverridesOfType(trackType)
                selector.setParameters(builder)
                val result = Media3TrackSelectionResult(
                    status = Media3TrackSelectionStatus.SELECTED,
                    trackId = "auto",
                    reason = if (alreadyAuto) "already_selected" else "auto",
                    generation = generation,
                )
                if (alreadyAuto) {
                    setPending(null)
                    onEmitEvent(result.toConfirmationEventMap(trackTypeLabel, "auto"))
                } else {
                    setPending(
                        PendingTrackConfirmation(
                            trackType = trackTypeLabel,
                            expectedWireId = "auto",
                            requestedTrackId = "auto",
                            generation = generation,
                        ),
                    )
                }
                return result
            }

            when (val match = Media3TrackIdentityMatcher.match(cleanId, hints, descriptors)) {
                is Media3TrackIdentityMatcher.Outcome.NotFound -> {
                    Media3TrackSelectionResult(
                        status = Media3TrackSelectionStatus.TRACK_NOT_FOUND,
                        trackId = cleanId.ifEmpty { null },
                        reason = match.reason,
                        generation = generation,
                    )
                }

                is Media3TrackIdentityMatcher.Outcome.Matched -> {
                    val descriptor = match.descriptor
                    if (!descriptor.supported) {
                        return Media3TrackSelectionResult(
                            status = Media3TrackSelectionStatus.UNSUPPORTED,
                            trackId = descriptor.wireId,
                            reason = "Track format unsupported by Media3 renderer (mime=${descriptor.mimeType}, codec=${descriptor.codec})",
                            generation = generation,
                        )
                    }
                    val target = trackMap[descriptor.wireId]
                        ?: return Media3TrackSelectionResult(
                            status = Media3TrackSelectionStatus.TRACK_NOT_FOUND,
                            trackId = descriptor.wireId,
                            reason = "Matched track '${descriptor.wireId}' is no longer present in active Tracks",
                            generation = generation,
                        )
                    val alreadySelected = target.first.isTrackSelected(target.second) &&
                        !selector.parameters.disabledTrackTypes.contains(trackType)
                    builder.setTrackTypeDisabled(trackType, false)
                        .clearOverridesOfType(trackType)
                        .addOverride(TrackSelectionOverride(target.first.mediaTrackGroup, listOf(target.second)))
                    selector.setParameters(builder)

                    val result = Media3TrackSelectionResult(
                        status = Media3TrackSelectionStatus.SELECTED,
                        trackId = descriptor.wireId,
                        reason = if (alreadySelected) "already_selected" else match.reason,
                        generation = generation,
                    )
                    if (alreadySelected) {
                        setPending(null)
                        onEmitEvent(result.toConfirmationEventMap(trackTypeLabel, cleanId.ifEmpty { descriptor.wireId }))
                    } else {
                        setPending(
                            PendingTrackConfirmation(
                                trackType = trackTypeLabel,
                                expectedWireId = descriptor.wireId,
                                requestedTrackId = cleanId.ifEmpty { descriptor.wireId },
                                expectedFormatId = descriptor.formatId,
                                expectedExternalUri = descriptor.externalUri,
                                generation = generation,
                            ),
                        )
                    }
                    result
                }
            }
        } catch (t: Throwable) {
            Media3TrackSelectionResult(
                status = Media3TrackSelectionStatus.BACKEND_REJECTED,
                trackId = cleanId.ifEmpty { null },
                reason = t.message ?: "Media3 failed to apply $trackTypeLabel track override",
                generation = generation,
            )
        }
    }

    /**
     * Processes ExoPlayer's `onTracksChanged`, rebuilding rich descriptors,
     * applying any pending initial/external overrides, emitting the `tracks`
     * snapshot, and confirming pending user selections.
     *
     * Returns `true` if at least one video track exists in [tracks].
     */
    fun onTracksChanged(
        tracks: Tracks,
        selector: DefaultTrackSelector?,
        generation: Int,
    ): Boolean {
        val videoList = ArrayList<Map<String, Any?>>()
        val audioList = ArrayList<Map<String, Any?>>()
        val subList = ArrayList<Map<String, Any?>>()

        audioTrackMap.clear()
        subtitleTrackMap.clear()
        audioDescriptors.clear()
        subtitleDescriptors.clear()

        var audioOrdinal = 1
        var subOrdinal = 1

        for ((groupIndex, group) in tracks.groups.withIndex()) {
            for (i in 0 until group.length) {
                val fmt = group.getTrackFormat(i)
                val selected = group.isTrackSelected(i)
                val supported = isGroupTrackSupported(group, i)
                val isDefault = (fmt.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0
                val isForced = (fmt.selectionFlags and C.SELECTION_FLAG_FORCED) != 0

                when (group.type) {
                    C.TRACK_TYPE_VIDEO -> {
                        val descriptor = Media3TrackDescriptor(
                            wireId = fmt.id ?: "v_${videoList.size + 1}",
                            formatId = fmt.id,
                            groupIndex = groupIndex,
                            trackIndex = i,
                            title = fmt.label,
                            label = fmt.label,
                            language = fmt.language,
                            codec = fmt.codecs ?: fmt.sampleMimeType,
                            mimeType = fmt.sampleMimeType,
                            isDefault = isDefault,
                            isForced = isForced,
                            width = fmt.width.takeIf { it > 0 },
                            height = fmt.height.takeIf { it > 0 },
                            fps = fmt.frameRate.takeIf { it > 0f }?.toDouble(),
                            selected = selected,
                            supported = supported,
                        )
                        videoList.add(descriptor.toVideoEventMap())
                    }

                    C.TRACK_TYPE_AUDIO -> {
                        val id = "a_${audioOrdinal++}"
                        audioTrackMap[id] = group to i
                        val descriptor = Media3TrackDescriptor(
                            wireId = id,
                            formatId = fmt.id,
                            groupIndex = groupIndex,
                            trackIndex = i,
                            title = fmt.label ?: fmt.language ?: "Audio ${audioOrdinal - 1}",
                            label = fmt.label,
                            language = fmt.language,
                            codec = fmt.codecs ?: fmt.sampleMimeType,
                            mimeType = fmt.sampleMimeType,
                            isDefault = isDefault,
                            isForced = isForced,
                            channelCount = fmt.channelCount.takeIf { it > 0 },
                            sampleRate = fmt.sampleRate.takeIf { it > 0 },
                            bitrate = fmt.bitrate.takeIf { it > 0 },
                            selected = selected,
                            supported = supported,
                        )
                        audioDescriptors.add(descriptor)
                        audioList.add(descriptor.toAudioEventMap())
                    }

                    C.TRACK_TYPE_TEXT -> {
                        val id = "s_${subOrdinal++}"
                        subtitleTrackMap[id] = group to i
                        val externalSub = fmt.id?.let { fmtId ->
                            externalSubtitles.firstOrNull { it.id == fmtId }
                        }
                        val descriptor = Media3TrackDescriptor(
                            wireId = id,
                            formatId = fmt.id,
                            groupIndex = groupIndex,
                            trackIndex = i,
                            title = fmt.label ?: fmt.language ?: "Subtitle ${subOrdinal - 1}",
                            label = fmt.label,
                            language = fmt.language,
                            codec = fmt.codecs ?: fmt.sampleMimeType,
                            mimeType = fmt.sampleMimeType,
                            isDefault = isDefault,
                            isForced = isForced,
                            externalUri = externalSub?.uri,
                            selected = selected,
                            supported = supported,
                        )
                        subtitleDescriptors.add(descriptor)
                        subList.add(descriptor.toSubtitleEventMap())
                    }
                }
            }
        }

        val appliedInitialOrExternal = applyPendingInitialAndExternalSelection(tracks, selector)

        onEmitEvent(
            mapOf(
                "type" to "tracks",
                "generation" to generation,
                "video" to videoList,
                "audio" to audioList,
                "subtitle" to subList,
            ),
        )

        if (!appliedInitialOrExternal) {
            reconcilePendingConfirmation(
                pending = pendingAudioConfirmation,
                descriptors = audioDescriptors,
                generation = generation,
                clearPending = { pendingAudioConfirmation = null },
            )
            reconcilePendingConfirmation(
                pending = pendingSubtitleConfirmation,
                descriptors = subtitleDescriptors,
                generation = generation,
                clearPending = { pendingSubtitleConfirmation = null },
            )
        }

        return videoList.isNotEmpty()
    }

    private fun reconcilePendingConfirmation(
        pending: PendingTrackConfirmation?,
        descriptors: List<Media3TrackDescriptor>,
        generation: Int,
        clearPending: () -> Unit,
    ) {
        if (pending == null) return
        if (pending.generation != generation) {
            clearPending()
            return
        }
        val selected = descriptors.firstOrNull { it.selected }
        when (pending.expectedWireId) {
            "no" -> {
                if (selected == null) {
                    clearPending()
                    onEmitEvent(
                        Media3TrackSelectionResult(
                            status = Media3TrackSelectionStatus.SELECTED,
                            trackId = "no",
                            reason = "confirmed_disabled",
                            generation = generation,
                        ).toConfirmationEventMap(pending.trackType, pending.requestedTrackId),
                    )
                }
            }

            "auto" -> {
                clearPending()
                onEmitEvent(
                    Media3TrackSelectionResult(
                        status = Media3TrackSelectionStatus.SELECTED,
                        trackId = selected?.wireId ?: "auto",
                        reason = "confirmed_auto",
                        generation = generation,
                    ).toConfirmationEventMap(pending.trackType, pending.requestedTrackId),
                )
            }

            else -> {
                if (pending.expectedFormatId != null &&
                    pendingSelectExternalSubtitleId == pending.expectedFormatId &&
                    descriptors.none { it.formatId == pending.expectedFormatId }
                ) {
                    return
                }
                val confirmed = selected?.takeIf { sel ->
                    sel.wireId == pending.expectedWireId ||
                        (pending.expectedFormatId != null && sel.formatId == pending.expectedFormatId) ||
                        (pending.expectedExternalUri != null &&
                            sel.externalUri?.equals(pending.expectedExternalUri, ignoreCase = true) == true)
                }
                clearPending()
                if (confirmed != null) {
                    onEmitEvent(
                        Media3TrackSelectionResult(
                            status = Media3TrackSelectionStatus.SELECTED,
                            trackId = confirmed.wireId,
                            reason = "confirmed_by_exoplayer",
                            generation = generation,
                        ).toConfirmationEventMap(pending.trackType, pending.requestedTrackId),
                    )
                } else {
                    onEmitEvent(
                        Media3TrackSelectionResult(
                            status = Media3TrackSelectionStatus.BACKEND_REJECTED,
                            trackId = selected?.wireId,
                            reason = "ExoPlayer selected '${selected?.wireId ?: "none"}' instead of requested '${pending.expectedWireId}'",
                            generation = generation,
                        ).toConfirmationEventMap(pending.trackType, pending.requestedTrackId),
                    )
                }
            }
        }
    }

    private fun applyPendingInitialAndExternalSelection(
        tracks: Tracks,
        selector: DefaultTrackSelector?,
    ): Boolean {
        if (selector == null) return false
        var appliedOverride = false

        val desiredAudioIdx = pendingInitialAudioIndex
        val desiredSubIdx = pendingInitialSubtitleIndex
        val desiredAudioHint = pendingInitialAudioIdentity
        val desiredSubHint = pendingInitialSubtitleIdentity

        if (desiredAudioIdx != null || desiredSubIdx != null || desiredAudioHint != null || desiredSubHint != null) {
            val snapshotSignature = buildString {
                for (group in tracks.groups) {
                    append(group.type).append(':').append(group.length).append('|')
                    for (i in 0 until group.length) {
                        val format = group.getTrackFormat(i)
                        append(format.id ?: "")
                            .append(':')
                            .append(format.sampleMimeType ?: "")
                            .append(':')
                            .append(format.language ?: "")
                            .append(';')
                    }
                }
            }
            if (snapshotSignature == pendingTrackSnapshotSignature) {
                pendingTrackSnapshotStableCount++
            } else {
                pendingTrackSnapshotSignature = snapshotSignature
                pendingTrackSnapshotStableCount = 1
            }
            val snapshotStable = pendingTrackSnapshotStableCount >= 2

            var builder: DefaultTrackSelector.Parameters.Builder? = null
            fun ensureBuilder(): DefaultTrackSelector.Parameters.Builder =
                builder ?: selector.buildUponParameters().also { builder = it }

            if (desiredAudioHint != null || desiredAudioIdx != null) {
                if (audioDescriptors.isNotEmpty()) {
                    val effectiveHint = (desiredAudioHint ?: Media3TrackIdentityHint()).let { h ->
                        if (h.fallbackIndex == null && desiredAudioIdx != null) h.copy(fallbackIndex = desiredAudioIdx) else h
                    }
                    when (val match = Media3TrackIdentityMatcher.match("", effectiveHint, audioDescriptors)) {
                        is Media3TrackIdentityMatcher.Outcome.Matched -> {
                            pendingInitialAudioIndex = null
                            pendingInitialAudioIdentity = null
                            val target = audioTrackMap[match.descriptor.wireId]
                            if (target != null && !target.first.isTrackSelected(target.second) && match.descriptor.supported) {
                                ensureBuilder()
                                    .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                                    .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                                    .addOverride(TrackSelectionOverride(target.first.mediaTrackGroup, listOf(target.second)))
                                appliedOverride = true
                            }
                        }

                        is Media3TrackIdentityMatcher.Outcome.NotFound -> {
                            if (snapshotStable) {
                                pendingInitialAudioIndex = null
                                pendingInitialAudioIdentity = null
                            }
                        }
                    }
                } else if (snapshotStable) {
                    pendingInitialAudioIndex = null
                    pendingInitialAudioIdentity = null
                }
            }

            if (desiredSubHint != null || desiredSubIdx != null) {
                if (desiredSubIdx == -1) {
                    if (tracks.groups.isNotEmpty()) {
                        pendingInitialSubtitleIndex = null
                        pendingInitialSubtitleIdentity = null
                        pendingSelectExternalSubtitleId = null
                        ensureBuilder()
                            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                        appliedOverride = true
                    }
                } else if (subtitleDescriptors.isNotEmpty()) {
                    val effectiveHint = (desiredSubHint ?: Media3TrackIdentityHint()).let { h ->
                        if (h.fallbackIndex == null && desiredSubIdx != null) h.copy(fallbackIndex = desiredSubIdx) else h
                    }
                    when (val match = Media3TrackIdentityMatcher.match("", effectiveHint, subtitleDescriptors)) {
                        is Media3TrackIdentityMatcher.Outcome.Matched -> {
                            pendingInitialSubtitleIndex = null
                            pendingInitialSubtitleIdentity = null
                            val target = subtitleTrackMap[match.descriptor.wireId]
                            if (target != null && !target.first.isTrackSelected(target.second) && match.descriptor.supported) {
                                ensureBuilder()
                                    .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                                    .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                                    .addOverride(TrackSelectionOverride(target.first.mediaTrackGroup, listOf(target.second)))
                                appliedOverride = true
                            }
                        }

                        is Media3TrackIdentityMatcher.Outcome.NotFound -> {
                            if (snapshotStable) {
                                pendingInitialSubtitleIndex = null
                                pendingInitialSubtitleIdentity = null
                            }
                        }
                    }
                } else if (snapshotStable) {
                    pendingInitialSubtitleIndex = null
                    pendingInitialSubtitleIdentity = null
                }
            }

            builder?.let { selector.setParameters(it) }
        }

        val pendingExtId = pendingSelectExternalSubtitleId
        if (pendingExtId != null) {
            for (group in tracks.groups) {
                if (group.type != C.TRACK_TYPE_TEXT) continue
                for (i in 0 until group.length) {
                    val fmt = group.getTrackFormat(i)
                    if (fmt.id == pendingExtId) {
                        pendingSelectExternalSubtitleId = null
                        if (!group.isTrackSelected(i)) {
                            selector.setParameters(
                                selector.buildUponParameters()
                                    .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                                    .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                                    .addOverride(TrackSelectionOverride(group.mediaTrackGroup, listOf(i))),
                            )
                            appliedOverride = true
                        }
                        return appliedOverride
                    }
                }
            }
        }
        return appliedOverride
    }

    private fun isGroupTrackSupported(group: Tracks.Group, trackIndex: Int): Boolean {
        if (group.isTrackSupported(trackIndex)) return true
        val support = group.getTrackSupport(trackIndex)
        return support == C.FORMAT_HANDLED || support == C.FORMAT_EXCEEDS_CAPABILITIES
    }
}
