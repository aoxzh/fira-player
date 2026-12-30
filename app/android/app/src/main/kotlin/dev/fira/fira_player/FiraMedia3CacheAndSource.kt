// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.net.Uri
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.FileDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import java.io.File

/**
 * Process-wide ref-counted holder for Media3 [SimpleCache] in `cacheDir/fira_media3_cache`.
 *
 * Media3 forbids creating two live [SimpleCache] instances on the same directory, so all
 * [FiraMedia3Controller] instances share one synchronized holder and release it cleanly
 * once no controller is actively using disk caching (which also allows Settings cache-clear
 * to delete `fira_media3_cache` without locked file handles).
 */
@OptIn(UnstableApi::class)
internal object FiraMedia3CacheHolder {
    private const val TAG = "FiraMedia3Cache"
    const val CACHE_DIR_NAME = "fira_media3_cache"
    private const val MIN_CACHE_BYTES = 64L * 1024L * 1024L // 64 MiB
    private const val DEFAULT_CACHE_BYTES = 1024L * 1024L * 1024L // 1 GiB
    private const val MAX_CACHE_BYTES = 16L * 1024L * 1024L * 1024L // 16 GiB

    private val lock = Any()
    private var cache: SimpleCache? = null
    private var dbProvider: StandaloneDatabaseProvider? = null
    private var configuredMaxBytes: Long = 0L
    private var refCount: Int = 0

    fun acquire(context: Context, requestedMaxBytes: Long): SimpleCache? = synchronized(lock) {
        val targetBytes = if (requestedMaxBytes > 0L) {
            requestedMaxBytes.coerceIn(MIN_CACHE_BYTES, MAX_CACHE_BYTES)
        } else {
            DEFAULT_CACHE_BYTES
        }
        val appCtx = context.applicationContext
        val cacheDir = File(appCtx.cacheDir, CACHE_DIR_NAME)

        // Only recreate an existing cache when idle (refCount == 0); never release out from under an active holder.
        if (cache != null && refCount == 0 && (!cacheDir.exists() || configuredMaxBytes != targetBytes)) {
            releaseInternalLocked()
        }

        if (cache == null) {
            try {
                if (!cacheDir.exists()) {
                    cacheDir.mkdirs()
                }
                val db = StandaloneDatabaseProvider(appCtx)
                val evictor = LeastRecentlyUsedCacheEvictor(targetBytes)
                cache = SimpleCache(cacheDir, evictor, db)
                dbProvider = db
                configuredMaxBytes = targetBytes
            } catch (t: Throwable) {
                Log.w(TAG, "Failed to initialize Media3 SimpleCache; falling back to uncached DataSource", t)
                releaseInternalLocked()
                return@synchronized null
            }
        }

        refCount++
        return@synchronized cache
    }

    fun releaseRef() = synchronized(lock) {
        if (refCount > 0) {
            refCount--
        }
        if (refCount == 0) {
            releaseInternalLocked()
        }
    }

    private fun releaseInternalLocked() {
        try {
            cache?.release()
        } catch (_: Throwable) {
        }
        cache = null
        dbProvider = null
        configuredMaxBytes = 0L
    }
}

/**
 * Builds RAM-aware [DefaultLoadControl], HTTP/Cache [DataSource.Factory], and
 * `MediaItem.SubtitleConfiguration`-based [MediaSource] instances for
 * [FiraMedia3Controller].
 */
@OptIn(UnstableApi::class)
internal class FiraMedia3SourceBuilder(
    private val activity: Activity,
    private val subtitleParserFactory: FiraOffsetSubtitleParserFactory,
) {
    companion object {
        private const val TAG = "FiraMedia3Source"
    }

    private var activeSimpleCache: SimpleCache? = null
    private var holdsCacheRef: Boolean = false

    fun isRemoteHttpUri(rawUri: String): Boolean {
        val trimmed = rawUri.trim()
        val lower = trimmed.lowercase()
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
            return false
        }
        val host = try {
            Uri.parse(trimmed).host?.trim()?.lowercase().orEmpty()
        } catch (_: Throwable) {
            ""
        }
        // Exclude local loopback Rust proxy (SMB/NFS/WebDAV/Blu-ray concat) from SimpleCache
        // so high-bitrate streams never contend on cache span locks during seek/subtitle reloads.
        if (host.isEmpty() || host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]") {
            return false
        }
        return true
    }

    fun releaseCacheRefIfNeeded(
        rawUri: String,
        cacheEnabled: Boolean,
        cacheMaxBytes: Long,
        previousCacheMaxBytes: Long,
    ) {
        val willUseDiskCache = cacheEnabled && isRemoteHttpUri(rawUri)
        if (holdsCacheRef && (!willUseDiskCache || cacheMaxBytes != previousCacheMaxBytes)) {
            releaseCacheRefIfHeld()
        }
    }

    fun releaseCacheRefIfHeld() {
        if (holdsCacheRef) {
            holdsCacheRef = false
            activeSimpleCache = null
            FiraMedia3CacheHolder.releaseRef()
        }
    }

    fun buildMediaSource(
        rawUri: String,
        headers: Map<String, String>,
        allowInsecureTls: Boolean,
        cacheEnabled: Boolean,
        cacheMaxBytes: Long,
        externalSubtitles: List<Media3ExternalSubtitleSpec>,
        selectedExternalSubId: String?,
    ): MediaSource {
        val mediaUri = toAndroidUri(rawUri)
        val videoDataSourceFactory = createVideoDataSourceFactory(
            rawUri = rawUri,
            headers = headers,
            allowInsecureTls = allowInsecureTls,
            cacheEnabled = cacheEnabled,
            cacheMaxBytes = cacheMaxBytes,
        )

        val subConfigs = externalSubtitles.map { sub ->
            MediaItem.SubtitleConfiguration.Builder(toAndroidUri(sub.uri))
                .setId(sub.id)
                .setMimeType(sub.mimeType)
                .setLabel(sub.title ?: "External")
                .setLanguage(sub.language)
                .setSelectionFlags(
                    if (selectedExternalSubId != null && sub.id == selectedExternalSubId) {
                        C.SELECTION_FLAG_DEFAULT
                    } else {
                        0
                    },
                )
                .build()
        }

        val mediaItem = MediaItem.Builder()
            .setUri(mediaUri)
            .setSubtitleConfigurations(subConfigs)
            .build()

        return DefaultMediaSourceFactory(videoDataSourceFactory)
            .setSubtitleParserFactory(subtitleParserFactory)
            .createMediaSource(mediaItem)
    }

    /**
     * Builds a RAM-aware [DefaultLoadControl] capped by byte budget so high-bitrate
     * 4K remux streams cannot trigger OOM kills on 1.5-2 GB Android TV boxes.
     */
    fun buildAdaptiveLoadControl(): DefaultLoadControl {
        val am = activity.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        val isLowRam = am?.isLowRamDevice == true
        val memInfo = ActivityManager.MemoryInfo()
        val totalRamMb = try {
            if (am != null) {
                am.getMemoryInfo(memInfo)
                memInfo.totalMem / (1024L * 1024L)
            } else {
                0L
            }
        } catch (_: Throwable) {
            0L
        }
        val memoryClassMb = am?.memoryClass ?: 128

        val targetBufferBytes: Int
        val minBufferMs: Int
        val maxBufferMs: Int
        when {
            isLowRam ||
                (totalRamMb > 0L && totalRamMb <= 2560L) ||
                (totalRamMb <= 0L && memoryClassMb <= 128) -> {
                targetBufferBytes = 36 * 1024 * 1024
                minBufferMs = 10_000
                maxBufferMs = 25_000
            }
            (totalRamMb > 0L && totalRamMb <= 4608L) ||
                (totalRamMb <= 0L && memoryClassMb <= 256) -> {
                targetBufferBytes = 72 * 1024 * 1024
                minBufferMs = 15_000
                maxBufferMs = 40_000
            }
            else -> {
                targetBufferBytes = 128 * 1024 * 1024
                minBufferMs = 15_000
                maxBufferMs = 60_000
            }
        }

        Log.i(
            TAG,
            "Adaptive LoadControl: lowRam=$isLowRam totalRamMb=$totalRamMb memClassMb=$memoryClassMb " +
                "targetBytes=${targetBufferBytes / (1024 * 1024)}MiB buffer=${minBufferMs}..${maxBufferMs}ms",
        )
        return DefaultLoadControl.Builder()
            .setTargetBufferBytes(targetBufferBytes)
            .setPrioritizeTimeOverSizeThresholds(false)
            .setBufferDurationsMs(
                /* minBufferMs = */ minBufferMs,
                /* maxBufferMs = */ maxBufferMs,
                /* bufferForPlaybackMs = */ 1_500,
                /* bufferForPlaybackAfterRebufferMs = */ 3_000,
            )
            .build()
    }

    fun toAndroidUri(raw: String): Uri {
        val trimmed = raw.trim()
        return if (trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true) ||
            trimmed.startsWith("content://", ignoreCase = true) ||
            trimmed.startsWith("file://", ignoreCase = true)
        ) {
            Uri.parse(trimmed)
        } else {
            Uri.fromFile(File(trimmed))
        }
    }

    fun guessSubtitleMime(uri: String, formatHint: String? = null): String? {
        val hint = formatHint?.trim()?.lowercase()?.removePrefix(".").orEmpty()
        when (hint) {
            "srt", "subrip" -> return MimeTypes.APPLICATION_SUBRIP
            "vtt", "webvtt" -> return MimeTypes.TEXT_VTT
            "ttml", "xml", "dfxp" -> return MimeTypes.APPLICATION_TTML
            "ass", "ssa" -> return MimeTypes.TEXT_SSA
        }
        val lower = uri.substringBefore('?').substringBefore('#').lowercase()
        return when {
            lower.endsWith(".srt") -> MimeTypes.APPLICATION_SUBRIP
            lower.endsWith(".vtt") -> MimeTypes.TEXT_VTT
            lower.endsWith(".ttml") || lower.endsWith(".xml") -> MimeTypes.APPLICATION_TTML
            lower.endsWith(".ass") || lower.endsWith(".ssa") -> MimeTypes.TEXT_SSA
            else -> null
        }
    }

    private fun createHttpDataSourceFactory(
        headers: Map<String, String>,
        allowInsecureTls: Boolean,
    ): OkHttpDataSource.Factory = FiraMedia3HttpClientHolder.createDataSourceFactory(
        headers = headers,
        allowInsecureTls = allowInsecureTls,
    )

    private fun createVideoDataSourceFactory(
        rawUri: String,
        headers: Map<String, String>,
        allowInsecureTls: Boolean,
        cacheEnabled: Boolean,
        cacheMaxBytes: Long,
    ): DataSource.Factory {
        val httpFactory = createHttpDataSourceFactory(headers, allowInsecureTls)
        val defaultUpstream = DefaultDataSource.Factory(activity, httpFactory)

        if (!cacheEnabled || !isRemoteHttpUri(rawUri)) {
            return defaultUpstream
        }

        val cache = acquireOrReuseSimpleCache(cacheMaxBytes) ?: return defaultUpstream

        return CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(defaultUpstream)
            .setCacheReadDataSourceFactory(FileDataSource.Factory())
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
    }

    private fun acquireOrReuseSimpleCache(maxBytes: Long): SimpleCache? {
        if (holdsCacheRef && activeSimpleCache != null) {
            return activeSimpleCache
        }
        val acquired = FiraMedia3CacheHolder.acquire(activity, maxBytes)
        if (acquired != null) {
            activeSimpleCache = acquired
            holdsCacheRef = true
        }
        return acquired
    }
}
