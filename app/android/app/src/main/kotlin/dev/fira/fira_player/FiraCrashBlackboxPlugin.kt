package dev.fira.fira_player

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Local-only crash & process-exit diagnostics blackbox for Android.
 *
 * Exposes MethodChannel `dev.fira.player/crash_blackbox`:
 * - `getExitHistory`: API 30+ `ActivityManager.getHistoricalProcessExitReasons`
 *   with PSS/RSS memory stats (returns empty list on API < 30).
 * - `getNativeCrashLog`: returns sanitized trailing native/JVM crash text.
 * - `clearNativeCrashLog`: removes persisted native crash logs.
 *
 * All URLs, passwords, tokens, IPs, emails, and private user/device paths are
 * redacted before writing to disk and before returning to Dart. Zero network I/O.
 */
class FiraCrashBlackboxPlugin(
    private val context: Context,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "FiraCrashBlackbox"
        const val METHOD_CHANNEL = "dev.fira.player/crash_blackbox"
        private const val CRASH_LOG_FILE = "fira-native-crash.log"
        private const val MAX_CRASH_LOG_BYTES = 128L * 1024L
        private const val MAX_READ_CHARS = 32_000
        private const val MAX_EXIT_RECORDS = 12
        private const val MAX_STACK_FRAMES = 32

        private val handlerInstalled = AtomicBoolean(false)
        private val fileLock = Any()

        private val urlRegex = Regex(
            """\b(https?|rtsp|rtmps?|smb|webdavs?|davs?|sftp|ftps?|nfs|wss?|file|fira)://[^\s'"<>)\]]+""",
            RegexOption.IGNORE_CASE,
        )
        private val cookieHeaderRegex = Regex(
            """(?i)(["']?(?:set-)?cookie["']?\s*[:=]\s*["']?)[^\r\n"'}]+""",
        )
        private val authHeaderRegex = Regex(
            """(?i)\b(authorization|proxy-authorization|x-emby-token|x-plex-token|x-media-browser-token)\s*[:=]\s*(?:(?:bearer|basic)\s+)?[^\s"',;&}]+""",
        )
        private val bearerRegex = Regex(
            """(?i)\b(bearer|basic)\s+[A-Za-z0-9\-._~+/=]{6,}""",
        )
        private val secretKvRegex = Regex(
            """(?i)(["']?(?:password|passwd|pwd|pass|token|access_token|refresh_token|api_?key|tmdb_?key|secret|client_secret|sig|signature|session|sid|credential)["']?\s*[:=]\s*["']?)[^\s"',;&}]+""",
        )
        private val jwtRegex = Regex(
            """\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{6,}\b""",
        )
        private val prefixedTokenRegex = Regex(
            """(?i)\b(?:sk|pk|gh[pousr]|pat)[-_][A-Za-z0-9_-]{16,}\b""",
        )
        private val hexTokenRegex = Regex(
            """(?<![A-Za-z0-9_/-])[A-Fa-f0-9]{32,}(?![A-Za-z0-9_/-])""",
        )
        private val emailRegex = Regex(
            """\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b""",
        )
        private val ipv4Regex = Regex(
            """\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b""",
        )
        private val ipv6Regex = Regex(
            """(?<![A-Za-z0-9_:])(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,6}:(?:[0-9a-fA-F]{1,4}:){0,5}(?:\d{1,3}\.){3}\d{1,3}|::(?:[fF]{4}:)?(?:\d{1,3}\.){3}\d{1,3}|(?:[0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4}){0,5}|::(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4}){0,5}:)?[0-9a-fA-F]{1,4})(?![A-Za-z0-9_:])""",
        )
        private val unixUserPathRegex = Regex(
            """/(?:Users|home)/[^/\s'"<>)]+""",
        )
        private val androidStoragePathRegex = Regex(
            """/(?:storage/emulated/\d+|sdcard|data/user/\d+/[^/\s'"<>)]+|data/data/[^/\s'"<>)]+)""",
        )
        private val winUserPathRegex = Regex(
            """[A-Za-z]:[/\\]Users[/\\][^/\\\s'"<>)]+""",
            RegexOption.IGNORE_CASE,
        )

        /**
         * Installs a non-destructive JVM `UncaughtExceptionHandler` that writes a
         * sanitized crash record to `<filesDir>/logs/fira-native-crash.log` and
         * then chains to the previous default handler.
         */
        fun installUncaughtExceptionHandler(context: Context) {
            if (!handlerInstalled.compareAndSet(false, true)) return
            val appCtx = context.applicationContext
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
                try {
                    recordUncaughtException(appCtx, thread, throwable)
                } catch (_: Throwable) {
                    // Never mask the original crash.
                } finally {
                    previous?.uncaughtException(thread, throwable)
                }
            }
        }

        /** Strips URLs, credentials, tokens, IPs, emails, and private paths. */
        fun sanitize(raw: String): String {
            if (raw.isEmpty()) return raw
            var out = raw
            out = cookieHeaderRegex.replace(out) { m -> "${m.groupValues[1]}[REDACTED]" }
            out = authHeaderRegex.replace(out) { m -> "${m.groupValues[1]}=[REDACTED]" }
            out = bearerRegex.replace(out) { m -> "${m.groupValues[1]} [REDACTED]" }
            out = urlRegex.replace(out) { m -> "${m.groupValues[1].lowercase(Locale.ROOT)}://[REDACTED]" }
            out = secretKvRegex.replace(out) { m -> "${m.groupValues[1]}[REDACTED]" }
            out = jwtRegex.replace(out, "[TOKEN_REDACTED]")
            out = prefixedTokenRegex.replace(out, "[TOKEN_REDACTED]")
            out = emailRegex.replace(out, "[EMAIL_REDACTED]")
            out = winUserPathRegex.replace(out, "[USER_PATH]")
            out = unixUserPathRegex.replace(out, "[USER_PATH]")
            out = androidStoragePathRegex.replace(out, "[APP_PATH]")
            out = ipv6Regex.replace(out, "[IP_REDACTED]")
            out = ipv4Regex.replace(out, "[IP_REDACTED]")
            out = hexTokenRegex.replace(out, "[TOKEN_REDACTED]")
            return out
        }

        private fun crashLogFile(context: Context): File {
            val dir = File(context.filesDir, "logs")
            if (!dir.exists()) {
                dir.mkdirs()
            }
            return File(dir, CRASH_LOG_FILE)
        }

        private fun recordUncaughtException(
            context: Context,
            thread: Thread,
            throwable: Throwable,
        ) {
            val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
                timeZone = TimeZone.getTimeZone("UTC")
            }
            val sb = StringBuilder()
            sb.appendLine("=== UncaughtException ${fmt.format(Date())} ===")
            sb.appendLine("Thread: ${sanitize(thread.name)}")
            sb.appendLine("SDK: ${Build.VERSION.SDK_INT} (${sanitize(Build.MODEL ?: "unknown")})")

            var current: Throwable? = throwable
            var depth = 0
            while (current != null && depth < 4) {
                val prefix = if (depth == 0) "Exception" else "Caused by"
                val msg = sanitize(current.message.orEmpty())
                sb.appendLine("$prefix: ${current.javaClass.name}: $msg")
                val frames = current.stackTrace.take(MAX_STACK_FRAMES)
                for (frame in frames) {
                    sb.appendLine("  at ${sanitize(frame.toString())}")
                }
                current = current.cause
                depth++
            }
            sb.appendLine()

            synchronized(fileLock) {
                val file = crashLogFile(context)
                if (file.exists() && file.length() >= MAX_CRASH_LOG_BYTES) {
                    val backup = File(file.parentFile, "$CRASH_LOG_FILE.1")
                    if (backup.exists()) backup.delete()
                    file.renameTo(backup)
                }
                file.appendText(sb.toString(), Charsets.UTF_8)
            }
        }

        private fun exitReasonLabel(reason: Int): String = when (reason) {
            1 -> "EXIT_SELF"
            2 -> "SIGNALED"
            3 -> "LOW_MEMORY"
            4 -> "CRASH"
            5 -> "CRASH_NATIVE"
            6 -> "ANR"
            7 -> "INITIALIZATION_FAILURE"
            8 -> "PERMISSION_CHANGE"
            9 -> "EXCESSIVE_RESOURCE_USAGE"
            10 -> "USER_REQUESTED"
            11 -> "USER_STOPPED"
            12 -> "DEPENDENCY_DIED"
            13 -> "OTHER"
            else -> "UNKNOWN"
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "FiraCrashBlackbox-IO").apply { isDaemon = true }
    }
    private val disposed = AtomicBoolean(false)

    fun dispose() {
        if (disposed.compareAndSet(false, true)) {
            ioExecutor.shutdown()
        }
    }

    private fun <T> runOffMainThread(
        method: String,
        fallback: T,
        result: MethodChannel.Result,
        task: () -> T,
    ) {
        if (disposed.get()) {
            result.success(fallback)
            return
        }
        try {
            ioExecutor.execute {
                val value = try {
                    task()
                } catch (t: Throwable) {
                    Log.w(TAG, "$method failed", t)
                    fallback
                }
                mainHandler.post {
                    try {
                        result.success(value)
                    } catch (_: Throwable) {
                        // Ignore if Flutter engine detached while work was in flight.
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            result.success(fallback)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getExitHistory" -> runOffMainThread(
                method = "getExitHistory",
                fallback = emptyList<Map<String, Any?>>(),
                result = result,
            ) { readHistoricalExitReasons() }
            "getNativeCrashLog" -> runOffMainThread<String?>(
                method = "getNativeCrashLog",
                fallback = null,
                result = result,
            ) { readNativeCrashLog() }
            "clearNativeCrashLog" -> runOffMainThread(
                method = "clearNativeCrashLog",
                fallback = false,
                result = result,
            ) { clearNativeCrashLog() }
            else -> result.notImplemented()
        }
    }

    private fun readHistoricalExitReasons(): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return emptyList()
        }
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            ?: return emptyList()
        val reasons = am.getHistoricalProcessExitReasons(context.packageName, 0, MAX_EXIT_RECORDS)
        return reasons.map { info ->
            mapOf(
                "reason" to exitReasonLabel(info.reason),
                "reasonCode" to info.reason,
                "status" to info.status,
                "importance" to info.importance,
                "pssKb" to info.pss,
                "rssKb" to info.rss,
                "timestampMs" to info.timestamp,
                "description" to info.description?.let { sanitize(it) },
                "processName" to sanitize(info.processName),
            )
        }
    }

    private fun readNativeCrashLog(): String? {
        val raw = synchronized(fileLock) {
            val file = crashLogFile(context)
            if (!file.exists()) return null
            file.readText(Charsets.UTF_8)
        }
        if (raw.isEmpty()) return null
        val sliced = if (raw.length > MAX_READ_CHARS) raw.takeLast(MAX_READ_CHARS) else raw
        return sanitize(sliced)
    }

    private fun clearNativeCrashLog(): Boolean {
        synchronized(fileLock) {
            val file = crashLogFile(context)
            val backup = File(file.parentFile, "$CRASH_LOG_FILE.1")
            if (file.exists()) file.delete()
            if (backup.exists()) backup.delete()
        }
        return true
    }
}
