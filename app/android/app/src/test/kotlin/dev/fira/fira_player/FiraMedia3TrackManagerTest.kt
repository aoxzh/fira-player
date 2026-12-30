// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FiraMedia3TrackManagerTest {

    private fun sampleAudioDescriptors(): List<Media3TrackDescriptor> = listOf(
        Media3TrackDescriptor(
            wireId = "a_1",
            formatId = "1",
            groupIndex = 1,
            trackIndex = 0,
            title = "English Atmos",
            label = "English Atmos",
            language = "en",
            codec = "ec-3",
            mimeType = "audio/eac3-joc",
            isDefault = true,
            isForced = false,
            channelCount = 6,
            sampleRate = 48000,
            bitrate = 768000,
            selected = true,
            supported = true,
        ),
        Media3TrackDescriptor(
            wireId = "a_2",
            formatId = "2",
            groupIndex = 2,
            trackIndex = 0,
            title = "Japanese TrueHD",
            label = "Japanese TrueHD",
            language = "ja",
            codec = "truehd",
            mimeType = "audio/true-hd",
            isDefault = false,
            isForced = false,
            channelCount = 8,
            sampleRate = 48000,
            bitrate = 3200000,
            selected = false,
            supported = true,
        ),
        Media3TrackDescriptor(
            wireId = "a_3",
            formatId = "3",
            groupIndex = 3,
            trackIndex = 0,
            title = "Director Commentary",
            label = "Director Commentary",
            language = "en",
            codec = "ac-3",
            mimeType = "audio/ac3",
            isDefault = false,
            isForced = false,
            channelCount = 2,
            sampleRate = 48000,
            bitrate = 192000,
            selected = false,
            supported = true,
        ),
    )

    @Test
    fun selectionResultOkIsTrueOnlyWhenStatusIsSelected() {
        val selected = Media3TrackSelectionResult(
            status = Media3TrackSelectionStatus.SELECTED,
            trackId = "a_2",
            reason = "matched_by_id",
            generation = 3,
        )
        assertTrue(selected.ok)
        assertEquals(true, selected.toMethodChannelMap()["ok"])
        assertEquals("selected", selected.toMethodChannelMap()["status"])
        assertEquals("a_2", selected.toMethodChannelMap()["trackId"])
        assertEquals(3, selected.toMethodChannelMap()["generation"])

        val confirmEvent = selected.toConfirmationEventMap("audio", "a_2")
        assertEquals("trackSelectionConfirmed", confirmEvent["type"])
        assertEquals("audio", confirmEvent["trackType"])
        assertEquals(true, confirmEvent["ok"])
        assertEquals("a_2", confirmEvent["requestedTrackId"])

        for (failureStatus in listOf(
            Media3TrackSelectionStatus.TRACK_NOT_FOUND,
            Media3TrackSelectionStatus.UNSUPPORTED,
            Media3TrackSelectionStatus.BACKEND_REJECTED,
        )) {
            val res = Media3TrackSelectionResult(status = failureStatus, trackId = "a_99", generation = 3)
            assertFalse(res.ok)
            assertEquals(false, res.toMethodChannelMap()["ok"])
            assertEquals(failureStatus.wireValue, res.toMethodChannelMap()["status"])
        }
    }

    @Test
    fun missingExplicitIdWithoutHintsReturnsNotFound() {
        val outcome = Media3TrackIdentityMatcher.match(
            requestedId = "a_99",
            hints = Media3TrackIdentityHint(),
            candidates = sampleAudioDescriptors(),
        )
        assertTrue(outcome is Media3TrackIdentityMatcher.Outcome.NotFound)
    }

    @Test
    fun stableIdentityHintsMatchAcrossShiftedTrackIndices() {
        // Suppose track index shifted from 0 to 1, and wireId changed from a_1 to a_2.
        val outcome = Media3TrackIdentityMatcher.match(
            requestedId = "stale_mpv_id",
            hints = Media3TrackIdentityHint(
                language = "jpn",
                codec = "mlp",
                channelCount = 8,
                fallbackIndex = 0, // Wrong index on purpose — identity must win!
            ),
            candidates = sampleAudioDescriptors(),
        )
        assertTrue(outcome is Media3TrackIdentityMatcher.Outcome.Matched)
        val matched = outcome as Media3TrackIdentityMatcher.Outcome.Matched
        assertEquals("a_2", matched.descriptor.wireId)
        assertEquals("matched_by_identity", matched.reason)
    }

    @Test
    fun wrongExplicitLanguageDoesNotFalselyMatchOtherLanguageByCodecOrFlags() {
        val outcome = Media3TrackIdentityMatcher.match(
            requestedId = "",
            hints = Media3TrackIdentityHint(
                language = "fr",
                codec = "eac3",
                isDefault = true,
                isForced = false,
                channelCount = 6,
            ),
            candidates = sampleAudioDescriptors(),
        )
        assertTrue(outcome is Media3TrackIdentityMatcher.Outcome.NotFound)
    }

    @Test
    fun fallbackIndexUsedOnlyAsLastResort() {
        val outcome = Media3TrackIdentityMatcher.match(
            requestedId = "",
            hints = Media3TrackIdentityHint(
                language = "fr", // No French track exists
                fallbackIndex = 2,
            ),
            candidates = sampleAudioDescriptors(),
        )
        assertTrue(outcome is Media3TrackIdentityMatcher.Outcome.Matched)
        val matched = outcome as Media3TrackIdentityMatcher.Outcome.Matched
        assertEquals("a_3", matched.descriptor.wireId)
        assertEquals("matched_by_fallback_index", matched.reason)
    }

    @Test
    fun externalUriMatchesMountedSubtitleTrackBeforeIndex() {
        val subs = listOf(
            Media3TrackDescriptor(
                wireId = "s_1",
                formatId = "10",
                groupIndex = 4,
                trackIndex = 0,
                title = "English Forced",
                label = "English Forced",
                language = "en",
                codec = "subrip",
                mimeType = "application/x-subrip",
                isDefault = false,
                isForced = true,
                selected = false,
                supported = true,
            ),
            Media3TrackDescriptor(
                wireId = "s_2",
                formatId = "ext_sub_1",
                groupIndex = 5,
                trackIndex = 0,
                title = "Chinese Sidecar",
                label = "Chinese Sidecar",
                language = "zh-Hans",
                codec = "subrip",
                mimeType = "application/x-subrip",
                isDefault = true,
                isForced = false,
                externalUri = "/storage/emulated/0/Movies/film.zh.srt",
                selected = false,
                supported = true,
            ),
        )

        val outcome = Media3TrackIdentityMatcher.match(
            requestedId = "old_id",
            hints = Media3TrackIdentityHint(
                externalUri = "/storage/emulated/0/Movies/film.zh.srt",
                fallbackIndex = 0,
            ),
            candidates = subs,
        )
        assertTrue(outcome is Media3TrackIdentityMatcher.Outcome.Matched)
        val matched = outcome as Media3TrackIdentityMatcher.Outcome.Matched
        assertEquals("s_2", matched.descriptor.wireId)
        assertEquals("matched_by_external_uri", matched.reason)
    }

    @Test
    fun richTrackEventMapsContainAllRequiredIdentityFields() {
        val audio = sampleAudioDescriptors().first().toAudioEventMap()
        assertEquals("a_1", audio["id"])
        assertEquals("1", audio["formatId"])
        assertEquals("English Atmos", audio["title"])
        assertEquals("English Atmos", audio["label"])
        assertEquals("en", audio["language"])
        assertEquals("ec-3", audio["codec"])
        assertEquals("audio/eac3-joc", audio["mimeType"])
        assertEquals(true, audio["isDefault"])
        assertEquals(false, audio["isForced"])
        assertEquals(6, audio["channels"])
        assertEquals(6, audio["channelCount"])
        assertEquals(48000, audio["sampleRate"])
        assertEquals(1, audio["groupIndex"])
        assertEquals(0, audio["trackIndex"])
        assertEquals(true, audio["supported"])

        assertTrue(Media3TrackIdentityMatcher.isUnsupportedBitmapSubtitle("/movie.sup", null))
        assertTrue(Media3TrackIdentityMatcher.isUnsupportedBitmapSubtitle("/movie.sub", "vobsub"))
        assertFalse(Media3TrackIdentityMatcher.isUnsupportedBitmapSubtitle("/movie.srt", "srt"))
    }
}
