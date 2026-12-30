// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Handles incoming `ACTION_VIEW`/`ACTION_SEND` media intents, `fira://` deep
 * links, zero-copy `content://` resolution / small sidecar caching, and
 * outbound external player intents.
 */
internal class FiraIncomingIntentHandler(
    private val activity: Activity,
) {
    companion object {
        const val FILE_DROP_CHANNEL = "dev.fira.player/file_drop"
        const val DEEP_LINK_CHANNEL = "dev.fira.player/deep_link"
        const val EXTERNAL_PLAYER_CHANNEL = "fira_player/external_player"

        private val ALLOWED_EXTERNAL_PLAYER_SCHEMES = setOf(
            "http", "https", "file", "content", "rtsp", "rtmp", "smb", "dav", "davs", "webdav",
        )
        private val SMALL_SIDECAR_EXTS = setOf(
            "srt", "ass", "ssa", "vtt", "sup", "sub", "idx",
            "m3u", "m3u8", "xspf", "pls",
        )
    }

    private val intentIoExecutorLock = Any()
    private var intentIoExecutor: ExecutorService? = null

    private var fileDropChannel: MethodChannel? = null
    private val pendingOpenedFiles = ArrayList<String>()
    private var fileDropReady: Boolean = false

    private var deepLinkChannel: MethodChannel? = null
    private var pendingInitialDeepLink: String? = null
    private var deepLinkReady: Boolean = false

    private var externalPlayerChannel: MethodChannel? = null

    fun attachChannels(messenger: BinaryMessenger) {
        fileDropChannel = MethodChannel(messenger, FILE_DROP_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialFiles" -> {
                        fileDropReady = true
                        val drained = synchronized(pendingOpenedFiles) {
                            val copy = ArrayList(pendingOpenedFiles)
                            pendingOpenedFiles.clear()
                            copy
                        }
                        result.success(drained)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        deepLinkChannel = MethodChannel(messenger, DEEP_LINK_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialDeepLink" -> {
                        deepLinkReady = true
                        val initial = pendingInitialDeepLink
                        pendingInitialDeepLink = null
                        result.success(initial)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        externalPlayerChannel = MethodChannel(messenger, EXTERNAL_PLAYER_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "launchIntent" -> result.success(launchExternalPlayerIntent(call))
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detachChannels() {
        fileDropChannel?.setMethodCallHandler(null)
        fileDropChannel = null
        fileDropReady = false
        deepLinkChannel?.setMethodCallHandler(null)
        deepLinkChannel = null
        deepLinkReady = false
        externalPlayerChannel?.setMethodCallHandler(null)
        externalPlayerChannel = null
    }

    fun shutdownExecutor() {
        synchronized(intentIoExecutorLock) {
            intentIoExecutor?.shutdownNow()
            intentIoExecutor = null
        }
    }

    fun captureIncomingViewIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_VIEW && action != Intent.ACTION_SEND) return

        val uris = LinkedHashSet<Uri>()
        intent.data?.let { uris.add(it) }
        intent.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i)?.uri?.let { uris.add(it) }
            }
        }
        if (action == Intent.ACTION_SEND) {
            val extraUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            extraUri?.let { uris.add(it) }
        }
        if (uris.isEmpty()) return

        val mediaUris = ArrayList<Uri>(uris.size)
        for (uri in uris) {
            if (uri.scheme.equals("fira", ignoreCase = true)) {
                dispatchIncomingDeepLink(uri.toString())
            } else {
                mediaUris.add(uri)
            }
        }
        if (mediaUris.isEmpty()) return

        val intentMimeType = intent.type
        val hasContentUri = mediaUris.any { it.scheme.equals("content", ignoreCase = true) }
        if (hasContentUri) {
            try {
                getOrCreateIntentIoExecutor().execute {
                    val resolvedPaths = resolveUriList(mediaUris, intentMimeType)
                    if (resolvedPaths.isNotEmpty()) {
                        deliverResolvedOpenedFiles(resolvedPaths)
                    }
                }
            } catch (_: Throwable) {
            }
        } else {
            val resolvedPaths = resolveUriList(mediaUris, intentMimeType)
            if (resolvedPaths.isNotEmpty()) {
                deliverResolvedOpenedFiles(resolvedPaths)
            }
        }
    }

    private fun resolveUriList(mediaUris: List<Uri>, intentMimeType: String?): List<String> {
        val resolvedPaths = ArrayList<String>(mediaUris.size)
        for (uri in mediaUris) {
            val resolved = resolveIncomingUri(uri, intentMimeType)
            if (!resolved.isNullOrBlank()) {
                resolvedPaths.add(resolved)
            }
        }
        return resolvedPaths
    }

    private fun getOrCreateIntentIoExecutor(): ExecutorService =
        synchronized(intentIoExecutorLock) {
            val existing = intentIoExecutor
            if (existing != null && !existing.isShutdown) {
                existing
            } else {
                Executors.newSingleThreadExecutor { runnable ->
                    Thread(runnable, "fira-intent-io").apply { isDaemon = true }
                }.also { intentIoExecutor = it }
            }
        }

    private fun dispatchIncomingDeepLink(rawUri: String) {
        val trimmed = rawUri.trim()
        if (trimmed.isEmpty()) return
        val channel = deepLinkChannel
        if (deepLinkReady && channel != null) {
            activity.runOnUiThread {
                try {
                    if (deepLinkChannel === channel) {
                        channel.invokeMethod("onDeepLink", trimmed)
                    } else {
                        pendingInitialDeepLink = trimmed
                    }
                } catch (_: Throwable) {
                    pendingInitialDeepLink = trimmed
                }
            }
        } else {
            pendingInitialDeepLink = trimmed
        }
    }

    private fun deliverResolvedOpenedFiles(resolvedPaths: List<String>) {
        val channel = fileDropChannel
        if (fileDropReady && channel != null) {
            activity.runOnUiThread {
                try {
                    if (fileDropChannel === channel) {
                        channel.invokeMethod("onFilesDropped", resolvedPaths)
                    } else {
                        synchronized(pendingOpenedFiles) {
                            pendingOpenedFiles.addAll(resolvedPaths)
                        }
                    }
                } catch (_: Throwable) {
                    synchronized(pendingOpenedFiles) {
                        pendingOpenedFiles.addAll(resolvedPaths)
                    }
                }
            }
        } else {
            synchronized(pendingOpenedFiles) {
                pendingOpenedFiles.addAll(resolvedPaths)
            }
        }
    }

    private fun resolveIncomingUri(uri: Uri, intentMimeType: String?): String? {
        val scheme = uri.scheme?.lowercase().orEmpty()
        return when (scheme) {
            "file" -> uri.path?.takeIf { it.isNotBlank() } ?: uri.toString()
            "http", "https", "rtsp", "rtmp", "rtmps", "rtp", "udp" -> uri.toString()
            "content" -> {
                try {
                    activity.contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                } catch (_: Throwable) {
                }
                val displayName = queryContentDisplayName(uri)
                val ext = displayName
                    ?.substringAfterLast('.', missingDelimiterValue = "")
                    ?.lowercase()
                    .orEmpty()
                if (ext in SMALL_SIDECAR_EXTS) {
                    copySmallContentUriToCache(uri, displayName ?: "opened.$ext") ?: uri.toString()
                } else {
                    val mime = (intentMimeType ?: activity.contentResolver.getType(uri)).orEmpty().lowercase()
                    if (mime.startsWith("audio/") && ext == "cue") null else uri.toString()
                }
            }
            else -> null
        }
    }

    private fun queryContentDisplayName(uri: Uri): String? {
        return try {
            activity.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    cursor.getString(0)?.trim()?.takeIf { it.isNotEmpty() }
                } else {
                    null
                }
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun copySmallContentUriToCache(uri: Uri, displayName: String): String? {
        return try {
            val safeName = displayName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                .ifBlank { "opened_sidecar" }
            val dir = File(activity.cacheDir, "opened_external").apply { mkdirs() }
            val outFile = File(dir, "${System.currentTimeMillis()}_$safeName")
            val maxBytes = 16L * 1024L * 1024L
            var written = 0L
            activity.contentResolver.openInputStream(uri)?.use { input ->
                outFile.outputStream().use { output ->
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        written += n
                        if (written > maxBytes) {
                            outFile.delete()
                            return null
                        }
                        output.write(buf, 0, n)
                    }
                }
            } ?: return null
            outFile.absolutePath
        } catch (_: Throwable) {
            null
        }
    }

    private fun resolveExternalPlayerUri(rawTarget: String): Uri? {
        val trimmed = rawTarget.trim()
        if (trimmed.isEmpty() || trimmed.any { it == '\u0000' || it == '\r' || it == '\n' }) {
            return null
        }
        val parsed = Uri.parse(trimmed)
        val scheme = parsed.scheme?.lowercase()
        if (scheme == null) {
            val file = File(trimmed)
            return try {
                FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", file)
            } catch (_: Throwable) {
                Uri.fromFile(file)
            }
        }
        if (scheme !in ALLOWED_EXTERNAL_PLAYER_SCHEMES) {
            return null
        }
        if (scheme == "file") {
            val filePath = parsed.path?.takeIf { it.isNotBlank() }
            if (filePath != null) {
                val file = File(filePath)
                return try {
                    FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", file)
                } catch (_: Throwable) {
                    parsed
                }
            }
        }
        return parsed
    }

    private fun launchExternalPlayerIntent(call: MethodCall): Boolean {
        val requestedAction = call.argument<String>("action")?.trim().orEmpty()
        if (requestedAction.isNotEmpty() && requestedAction != Intent.ACTION_VIEW) {
            return false
        }
        val rawUri = call.argument<String>("uri")?.trim().orEmpty()
        val mediaUri = resolveExternalPlayerUri(rawUri) ?: return false

        val rawMime = call.argument<String>("mimeType")?.trim().orEmpty()
        if (rawMime.any { it == '\u0000' || it == '\r' || it == '\n' }) {
            return false
        }
        val safeMime = rawMime.ifEmpty { "video/*" }

        val targetPackage = call.argument<String>("packageName")
            ?.trim()
            ?.takeIf { it.isNotEmpty() && !it.any { c -> c == '\u0000' || c == '\r' || c == '\n' } }
        val cleanTitle = call.argument<String>("title")
            ?.trim()
            ?.takeIf { it.isNotEmpty() && !it.any { c -> c == '\u0000' || c == '\r' || c == '\n' } }
        val rawSubUri = call.argument<String>("subtitleUri")?.trim().orEmpty()
        val subtitleUri = if (rawSubUri.isNotEmpty()) resolveExternalPlayerUri(rawSubUri) else null

        val viewIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(mediaUri, safeMime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            if (cleanTitle != null) {
                putExtra("title", cleanTitle)
                putExtra(Intent.EXTRA_TITLE, cleanTitle)
            }
            if (subtitleUri != null) {
                putExtra("subs", arrayOf(subtitleUri))
                putExtra("subtitles_location", subtitleUri.toString())
                val clip = ClipData.newRawUri("media", mediaUri)
                clip.addItem(ClipData.Item(subtitleUri))
                clipData = clip
            }
            if (targetPackage != null) {
                setPackage(targetPackage)
            }
        }

        return try {
            if (targetPackage != null) {
                activity.startActivity(viewIntent)
            } else {
                val chooser = Intent.createChooser(viewIntent, cleanTitle ?: "Open with").apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                activity.startActivity(chooser)
            }
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        } catch (_: Throwable) {
            false
        }
    }
}
