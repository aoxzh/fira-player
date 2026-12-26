package dev.fira.fira_player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.annotation.OptIn
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import java.io.ByteArrayOutputStream
import java.io.File
import java.lang.ref.WeakReference
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.URL
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/**
 * Foreground MediaPlayback Service powered by AndroidX Media3
 * [MediaSessionService], [MediaSession], [DefaultMediaNotificationProvider],
 * and [SimpleBasePlayer].
 *
 * Responsibilities:
 * - Keeps background audio playback alive when `backgroundAudioEnabled == true`.
 * - Publishes lock-screen, Quick Settings media card, Bluetooth AVRCP, and
 *   Android Auto transport controls using a crisp monochrome notification icon
 *   (`R.drawable.ic_stat_fira_player`).
 * - Loads poster artwork asynchronously off the main thread from local file
 *   paths or HTTP(S) URLs with bounded 512px decode & SSRF/timeout guards.
 * - Manages [AudioFocusRequest] (ducking, transient pause/resume, permanent loss)
 *   and [AudioManager.ACTION_AUDIO_BECOMING_NOISY] (headphone unplug auto-pause).
 * - Forwards transport callbacks back to Flutter over `dev.fira.player/media_session`.
 */
@OptIn(UnstableApi::class)
class FiraMediaPlaybackService : MediaSessionService() {

    data class SessionSnapshot(
        val active: Boolean = false,
        val title: String = "Fira Player",
        val subtitle: String = "",
        val durationMs: Long = 0L,
        val artworkPath: String? = null,
        val artworkUrl: String? = null,
        val backgroundAudioEnabled: Boolean = true,
        val isPlaying: Boolean = false,
        val positionMs: Long = 0L,
        val speed: Float = 1.0f,
        val canSkipNext: Boolean = false,
        val canSkipPrev: Boolean = false,
        val updatedAtElapsedMs: Long = SystemClock.elapsedRealtime(),
    ) {
        val effectiveArtworkSource: String?
            get() = artworkUrl?.trim()?.takeIf { it.isNotEmpty() }
                ?: artworkPath?.trim()?.takeIf { it.isNotEmpty() }
    }

    companion object {
        private const val TAG = "FiraMediaSessionSvc"
        private const val NOTIFICATION_CHANNEL_ID = "fira_media_playback"
        private const val NOTIFICATION_CHANNEL_NAME = "Media Playback"
        private const val NOTIFICATION_ID = 9411
        private const val SEEK_STEP_MS = 10_000L
        private const val MAX_ARTWORK_DIM = 512
        private const val MAX_ARTWORK_DOWNLOAD_BYTES = 4 * 1024 * 1024 // 4 MiB
        private const val ARTWORK_CONNECT_TIMEOUT_MS = 4_000
        private const val ARTWORK_READ_TIMEOUT_MS = 6_000
        private const val MAX_ARTWORK_REDIRECTS = 3

        private const val ACTION_SYNC = "dev.fira.player.media.SYNC"
        private const val ACTION_STOP_SERVICE = "dev.fira.player.media.STOP_SERVICE"
        private const val EXTRA_START_FOREGROUND = "dev.fira.player.media.START_FOREGROUND"
        private const val REQ_LAUNCH = 2000

        private val BLOCKED_METADATA_HOSTS = setOf(
            "metadata.google.internal",
            "metadata.goog",
            "instance-data",
            "instance-data.ec2.internal",
        )

        private val mainHandler = Handler(Looper.getMainLooper())
        private val lock = Any()

        @Volatile
        private var snapshot: SessionSnapshot = SessionSnapshot()

        @Volatile
        private var runningServiceRef: WeakReference<FiraMediaPlaybackService>? = null

        @Volatile
        private var actionListener: ((String, Map<String, Any?>) -> Unit)? = null

        fun setActionListener(listener: ((String, Map<String, Any?>) -> Unit)?) {
            actionListener = listener
        }

        fun isSessionActive(): Boolean = snapshot.active

        fun isBackgroundAudioEnabled(): Boolean = snapshot.active && snapshot.backgroundAudioEnabled

        fun isCurrentlyPlaying(): Boolean = snapshot.active && snapshot.isPlaying

        fun onMemoryPressure(level: Int) {
            if (level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
                runningServiceRef?.get()?.clearArtworkCache()
            }
        }

        fun setBackgroundAudioEnabled(context: Context, enabled: Boolean): Boolean {
            synchronized(lock) {
                snapshot = snapshot.copy(
                    backgroundAudioEnabled = enabled,
                    updatedAtElapsedMs = SystemClock.elapsedRealtime(),
                )
            }
            runningServiceRef?.get()?.let { svc ->
                mainHandler.post { svc.applySnapshot(snapshot, forceForeground = false) }
            }
            return true
        }

        fun startOrUpdateSession(
            context: Context,
            title: String,
            subtitle: String?,
            durationMs: Long,
            artworkPath: String?,
            backgroundAudioEnabled: Boolean,
            isPlaying: Boolean,
            positionMs: Long,
            speed: Float,
            canSkipNext: Boolean,
            canSkipPrev: Boolean,
            artworkUrl: String? = null,
        ): Boolean {
            val cleanTitle = title.trim().ifEmpty { "Fira Player" }
            val next = SessionSnapshot(
                active = true,
                title = cleanTitle,
                subtitle = subtitle?.trim().orEmpty(),
                durationMs = durationMs.coerceAtLeast(0L),
                artworkPath = artworkPath?.trim()?.takeIf { it.isNotEmpty() },
                artworkUrl = artworkUrl?.trim()?.takeIf { it.isNotEmpty() },
                backgroundAudioEnabled = backgroundAudioEnabled,
                isPlaying = isPlaying,
                positionMs = positionMs.coerceAtLeast(0L),
                speed = if (speed.isFinite() && speed > 0f) speed else 1.0f,
                canSkipNext = canSkipNext,
                canSkipPrev = canSkipPrev,
                updatedAtElapsedMs = SystemClock.elapsedRealtime(),
            )
            synchronized(lock) {
                snapshot = next
            }
            val running = runningServiceRef?.get()
            if (running != null && !running.isReleased && running.mediaSession != null) {
                mainHandler.post {
                    if (!running.isReleased && running.mediaSession != null) {
                        running.applySnapshot(next, forceForeground = false)
                    } else if (snapshot.active) {
                        startServiceCompat(
                            context.applicationContext,
                            ACTION_SYNC,
                            startAsForeground = snapshot.isPlaying,
                        )
                    }
                }
                return true
            }
            return startServiceCompat(
                context.applicationContext,
                ACTION_SYNC,
                startAsForeground = isPlaying,
            )
        }

        fun updatePlaybackState(
            context: Context,
            isPlaying: Boolean,
            positionMs: Long,
            speed: Float,
            canSkipNext: Boolean,
            canSkipPrev: Boolean,
            durationMs: Long? = null,
            title: String? = null,
            subtitle: String? = null,
            artworkPath: String? = null,
            backgroundAudioEnabled: Boolean? = null,
            artworkUrl: String? = null,
        ): Boolean {
            val updated: SessionSnapshot
            synchronized(lock) {
                val cur = snapshot
                updated = cur.copy(
                    active = true,
                    isPlaying = isPlaying,
                    positionMs = positionMs.coerceAtLeast(0L),
                    speed = if (speed.isFinite() && speed > 0f) speed else 1.0f,
                    canSkipNext = canSkipNext,
                    canSkipPrev = canSkipPrev,
                    durationMs = durationMs?.coerceAtLeast(0L) ?: cur.durationMs,
                    title = title?.trim()?.takeIf { it.isNotEmpty() } ?: cur.title,
                    subtitle = subtitle?.trim() ?: cur.subtitle,
                    artworkPath = if (artworkPath != null) {
                        artworkPath.trim().takeIf { it.isNotEmpty() }
                    } else {
                        cur.artworkPath
                    },
                    artworkUrl = if (artworkUrl != null) {
                        artworkUrl.trim().takeIf { it.isNotEmpty() }
                    } else {
                        cur.artworkUrl
                    },
                    backgroundAudioEnabled = backgroundAudioEnabled ?: cur.backgroundAudioEnabled,
                    updatedAtElapsedMs = SystemClock.elapsedRealtime(),
                )
                snapshot = updated
            }
            val running = runningServiceRef?.get()
            if (running != null && !running.isReleased && running.mediaSession != null) {
                mainHandler.post {
                    if (!running.isReleased && running.mediaSession != null) {
                        running.applySnapshot(updated, forceForeground = false)
                    } else if (snapshot.active) {
                        startServiceCompat(
                            context.applicationContext,
                            ACTION_SYNC,
                            startAsForeground = snapshot.isPlaying,
                        )
                    }
                }
                return true
            }
            return startServiceCompat(
                context.applicationContext,
                ACTION_SYNC,
                startAsForeground = isPlaying,
            )
        }

        fun stopSession(context: Context): Boolean {
            synchronized(lock) {
                snapshot = SessionSnapshot(active = false)
            }
            val running = runningServiceRef?.get()
            if (running != null) {
                mainHandler.post { running.shutdownService() }
                return true
            }
            return try {
                val intent = Intent(context.applicationContext, FiraMediaPlaybackService::class.java)
                context.applicationContext.stopService(intent)
                true
            } catch (_: Throwable) {
                false
            }
        }

        fun dispatchAction(type: String, extras: Map<String, Any?> = emptyMap()) {
            val listener = actionListener ?: return
            mainHandler.post {
                try {
                    listener(type, extras)
                } catch (_: Throwable) {
                    // Never crash service callbacks if Flutter engine detached.
                }
            }
        }

        private fun startServiceCompat(
            context: Context,
            action: String,
            startAsForeground: Boolean,
        ): Boolean {
            val intent = Intent(context, FiraMediaPlaybackService::class.java).apply {
                this.action = action
                putExtra(EXTRA_START_FOREGROUND, startAsForeground)
            }
            return try {
                if (startAsForeground && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ContextCompat.startForegroundService(context, intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (_: Throwable) {
                // On Android 12+ ForegroundServiceStartNotAllowedException may fire if
                // started while already backgrounded; degrade gracefully.
                try {
                    intent.putExtra(EXTRA_START_FOREGROUND, false)
                    context.startService(intent)
                    true
                } catch (_: Throwable) {
                    false
                }
            }
        }

        /**
         * Validates that an artwork HTTP(S) URL does not target link-local,
         * cloud metadata, unspecified, or multicast addresses.
         * Private LAN hosts (e.g. Jellyfin/Emby/Plex/NAS) and local bridge
         * proxies remain allowed for self-hosted media libraries.
         */
        internal fun isSafeArtworkUrl(rawUrl: String): Boolean {
            val uri = try {
                Uri.parse(rawUrl)
            } catch (_: Throwable) {
                return false
            }
            val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return false
            if (scheme != "http" && scheme != "https") return false
            val host = uri.host?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() }
                ?: return false
            if (host in BLOCKED_METADATA_HOSTS || host.endsWith(".internal")) return false
            return try {
                val addresses = InetAddress.getAllByName(host)
                if (addresses.isEmpty()) return false
                addresses.all { addr -> !isBlockedArtworkAddress(addr) }
            } catch (_: Throwable) {
                false
            }
        }

        private fun isBlockedArtworkAddress(addr: InetAddress): Boolean {
            if (addr.isAnyLocalAddress || addr.isLinkLocalAddress || addr.isMulticastAddress) {
                return true
            }
            if (addr is Inet4Address) {
                val bytes = addr.address
                val b0 = bytes[0].toInt() and 0xFF
                val b1 = bytes[1].toInt() and 0xFF
                // Block 0.0.0.0/8 and 169.254.0.0/16 (link-local / cloud metadata)
                if (b0 == 0 || (b0 == 169 && b1 == 254)) return true
            } else if (addr is Inet6Address) {
                val bytes = addr.address
                val b0 = bytes[0].toInt() and 0xFF
                val b1 = bytes[1].toInt() and 0xFF
                // Block fe80::/10 link-local
                if (b0 == 0xFE && (b1 and 0xC0) == 0x80) return true
            }
            return false
        }
    }

    /**
     * Media3 [SimpleBasePlayer] bridging Flutter/libmpv/Media3 playback state and
     * system transport commands into AndroidX [MediaSession].
     */
    private inner class FiraBridgePlayer : SimpleBasePlayer(Looper.getMainLooper()) {
        private var currentState: SessionSnapshot = SessionSnapshot()
        private var currentArtworkBytes: ByteArray? = null

        fun updateSnapshot(next: SessionSnapshot, artworkBytes: ByteArray?) {
            currentState = next
            currentArtworkBytes = artworkBytes
            invalidateState()
        }

        fun updateArtwork(artworkBytes: ByteArray?) {
            currentArtworkBytes = artworkBytes
            invalidateState()
        }

        fun clearSession() {
            currentState = SessionSnapshot(active = false)
            currentArtworkBytes = null
            invalidateState()
        }

        override fun getState(): State {
            val s = currentState
            val commandsBuilder = Player.Commands.Builder()
                .addAll(
                    Player.COMMAND_PLAY_PAUSE,
                    Player.COMMAND_STOP,
                    Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
                    Player.COMMAND_SEEK_BACK,
                    Player.COMMAND_SEEK_FORWARD,
                    Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
                    Player.COMMAND_GET_METADATA,
                    Player.COMMAND_GET_TIMELINE,
                )
            if (s.canSkipNext) {
                commandsBuilder.addAll(
                    Player.COMMAND_SEEK_TO_NEXT,
                    Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                )
            }
            if (s.canSkipPrev) {
                commandsBuilder.addAll(
                    Player.COMMAND_SEEK_TO_PREVIOUS,
                    Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                )
            }

            val builder = State.Builder()
                .setAvailableCommands(commandsBuilder.build())
                .setSeekBackIncrementMs(SEEK_STEP_MS)
                .setSeekForwardIncrementMs(SEEK_STEP_MS)
                .setPlaybackParameters(PlaybackParameters(s.speed))

            if (!s.active) {
                return builder
                    .setPlaybackState(Player.STATE_IDLE)
                    .setPlayWhenReady(false, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                    .setPlaylist(emptyList())
                    .build()
            }

            val metadataBuilder = MediaMetadata.Builder()
                .setTitle(s.title)
                .setDisplayTitle(s.title)
                .setMediaType(MediaMetadata.MEDIA_TYPE_MOVIE)
            if (s.subtitle.isNotEmpty()) {
                metadataBuilder
                    .setArtist(s.subtitle)
                    .setSubtitle(s.subtitle)
            }
            currentArtworkBytes?.let { bytes ->
                metadataBuilder.setArtworkData(bytes, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
            }
            val metadata = metadataBuilder.build()

            val mediaItem = MediaItem.Builder()
                .setMediaId("fira_active_media")
                .setMediaMetadata(metadata)
                .build()

            val durationUs = if (s.durationMs > 0L) Util.msToUs(s.durationMs) else C.TIME_UNSET
            val itemData = MediaItemData.Builder("fira_active_media")
                .setMediaItem(mediaItem)
                .setMediaMetadata(metadata)
                .setDurationUs(durationUs)
                .setIsSeekable(s.durationMs > 0L)
                .build()

            val positionSupplier = PositionSupplier {
                if (!s.isPlaying) {
                    s.positionMs.coerceAtLeast(0L)
                } else {
                    val elapsed = (SystemClock.elapsedRealtime() - s.updatedAtElapsedMs)
                        .coerceAtLeast(0L)
                    val estimated = s.positionMs + (elapsed * s.speed).toLong()
                    if (s.durationMs > 0L) {
                        estimated.coerceIn(0L, s.durationMs)
                    } else {
                        estimated.coerceAtLeast(0L)
                    }
                }
            }

            return builder
                .setPlaybackState(Player.STATE_READY)
                .setPlayWhenReady(s.isPlaying, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                .setPlaylist(listOf(itemData))
                .setCurrentMediaItemIndex(0)
                .setContentPositionMs(positionSupplier)
                .build()
        }

        override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
            if (playWhenReady) {
                dispatchAction("play")
            } else {
                resumeOnFocusGain = false
                dispatchAction("pause")
            }
            return Futures.immediateVoidFuture()
        }

        override fun handleSeek(
            mediaItemIndex: Int,
            positionMs: Long,
            seekCommand: Int,
        ): ListenableFuture<*> {
            when (seekCommand) {
                Player.COMMAND_SEEK_BACK ->
                    dispatchAction("seekRelative", mapOf("offsetMs" to -SEEK_STEP_MS))
                Player.COMMAND_SEEK_FORWARD ->
                    dispatchAction("seekRelative", mapOf("offsetMs" to SEEK_STEP_MS))
                Player.COMMAND_SEEK_TO_NEXT,
                Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                -> dispatchAction("next")
                Player.COMMAND_SEEK_TO_PREVIOUS,
                Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                -> dispatchAction("previous")
                else -> {
                    val targetMs = if (positionMs == C.TIME_UNSET) 0L else positionMs.coerceAtLeast(0L)
                    dispatchAction("seekTo", mapOf("positionMs" to targetMs))
                }
            }
            return Futures.immediateVoidFuture()
        }

        override fun handleStop(): ListenableFuture<*> {
            dispatchAction("stop")
            mainHandler.post { shutdownService() }
            return Futures.immediateVoidFuture()
        }
    }

    private var bridgePlayer: FiraBridgePlayer? = null
    @Volatile
    private var mediaSession: MediaSession? = null
    @Volatile
    private var isReleased: Boolean = false
    private var audioManager: AudioManager? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus: Boolean = false
    private var resumeOnFocusGain: Boolean = false
    private var isDucked: Boolean = false
    private var noisyReceiverRegistered: Boolean = false

    private val artworkExecutor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "fira-artwork-loader").apply { isDaemon = true }
    }
    private val artworkGeneration = AtomicLong(0L)

    @Volatile
    private var cachedArtworkSource: String? = null

    @Volatile
    private var cachedArtworkBytes: ByteArray? = null

    @Volatile
    private var inFlightArtworkSource: String? = null

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                hasAudioFocus = false
                resumeOnFocusGain = false
                if (isDucked) {
                    isDucked = false
                    dispatchAction("restoreVolume", mapOf("volumeFactor" to 1.0))
                }
                dispatchAction("pause")
            }

            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                hasAudioFocus = false
                resumeOnFocusGain = snapshot.isPlaying
                if (isDucked) {
                    isDucked = false
                    dispatchAction("restoreVolume", mapOf("volumeFactor" to 1.0))
                }
                dispatchAction("pause")
            }

            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                isDucked = true
                dispatchAction("duckVolume", mapOf("volumeFactor" to 0.25))
            }

            AudioManager.AUDIOFOCUS_GAIN -> {
                hasAudioFocus = true
                if (isDucked) {
                    isDucked = false
                    dispatchAction("restoreVolume", mapOf("volumeFactor" to 1.0))
                } else if (resumeOnFocusGain) {
                    resumeOnFocusGain = false
                    dispatchAction("play")
                }
            }
        }
    }

    private val becomingNoisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                resumeOnFocusGain = false
                dispatchAction("audioBecomingNoisy")
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        runningServiceRef = WeakReference(this)
        audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        ensureNotificationChannel()

        val notificationProvider = DefaultMediaNotificationProvider.Builder(this)
            .setChannelId(NOTIFICATION_CHANNEL_ID)
            .setNotificationId(NOTIFICATION_ID)
            .build()
            .apply {
                setSmallIcon(R.drawable.ic_stat_fira_player)
            }
        setMediaNotificationProvider(notificationProvider)

        val player = FiraBridgePlayer().also { bridgePlayer = it }
        val session = MediaSession.Builder(this, player)
            .setId("FiraMediaPlaybackSession")
            .setSessionActivity(createLaunchActivityIntent())
            .build()
        mediaSession = session
        addSession(session)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? {
        return mediaSession
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP_SERVICE) {
            shutdownService()
            return START_NOT_STICKY
        }

        super.onStartCommand(intent, flags, startId)

        val current = snapshot
        if (!current.active) {
            shutdownService()
            return START_NOT_STICKY
        }

        val forceForeground = intent?.getBooleanExtra(EXTRA_START_FOREGROUND, false) == true
        applySnapshot(current, forceForeground = forceForeground)
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val current = snapshot
        if (!current.active || !current.backgroundAudioEnabled || !current.isPlaying) {
            shutdownService()
        }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            clearArtworkCache()
        }
    }

    override fun onDestroy() {
        releaseAllResources()
        if (runningServiceRef?.get() === this) {
            runningServiceRef = null
        }
        super.onDestroy()
    }

    private fun applySnapshot(state: SessionSnapshot, forceForeground: Boolean) {
        if (isReleased) return
        if (!state.active) {
            shutdownService()
            return
        }

        if (state.isPlaying) {
            requestAudioFocusIfNeeded()
            registerBecomingNoisyReceiver()
        } else {
            unregisterBecomingNoisyReceiver()
        }

        val source = state.effectiveArtworkSource
        val immediateArtwork = when {
            source == null -> {
                cachedArtworkSource = null
                cachedArtworkBytes = null
                inFlightArtworkSource = null
                artworkGeneration.incrementAndGet()
                null
            }
            source == cachedArtworkSource -> cachedArtworkBytes
            source == inFlightArtworkSource -> null
            else -> {
                loadArtworkAsync(source)
                null
            }
        }

        bridgePlayer?.updateSnapshot(state, immediateArtwork)

        mediaSession?.let { session ->
            try {
                onUpdateNotification(session, forceForeground || state.isPlaying)
            } catch (t: Throwable) {
                Log.w(TAG, "Media3 notification update warning: ${t.message}")
            }
        }
    }

    private fun loadArtworkAsync(source: String) {
        if (isReleased) return
        inFlightArtworkSource = source
        val gen = artworkGeneration.incrementAndGet()
        try {
            artworkExecutor.execute {
                val bytes = decodeArtworkBytesOffMainThread(source)
                mainHandler.post {
                    if (inFlightArtworkSource == source) {
                        inFlightArtworkSource = null
                    }
                    if (isReleased || artworkGeneration.get() != gen) return@post
                    if (!snapshot.active || snapshot.effectiveArtworkSource != source) return@post
                    cachedArtworkSource = source
                    cachedArtworkBytes = bytes
                    bridgePlayer?.updateArtwork(bytes)
                }
            }
        } catch (_: Throwable) {
            if (inFlightArtworkSource == source) {
                inFlightArtworkSource = null
            }
            // Executor already shut down during service teardown.
        }
    }

    private fun decodeArtworkBytesOffMainThread(source: String): ByteArray? {
        val trimmed = source.trim()
        if (trimmed.isEmpty()) return null
        return try {
            val lower = trimmed.lowercase(Locale.ROOT)
            when {
                lower.startsWith("http://") || lower.startsWith("https://") ->
                    downloadAndNormalizeArtwork(trimmed)
                lower.startsWith("file://") -> {
                    val filePath = Uri.parse(trimmed).path ?: return null
                    decodeFileToBoundedJpeg(File(filePath))
                }
                else -> decodeFileToBoundedJpeg(File(trimmed))
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun decodeFileToBoundedJpeg(file: File): ByteArray? {
        if (!file.exists() || !file.isFile) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val opts = BitmapFactory.Options().apply {
            inSampleSize = computeInSampleSize(bounds.outWidth, bounds.outHeight, MAX_ARTWORK_DIM)
        }
        val decoded = BitmapFactory.decodeFile(file.absolutePath, opts) ?: return null
        return compressBoundedBitmap(decoded)
    }

    private fun downloadAndNormalizeArtwork(initialUrl: String): ByteArray? {
        var currentUrl = initialUrl
        for (hop in 0..MAX_ARTWORK_REDIRECTS) {
            if (!isSafeArtworkUrl(currentUrl)) return null
            val conn = (URL(currentUrl).openConnection() as? HttpURLConnection) ?: return null
            try {
                conn.instanceFollowRedirects = false
                conn.connectTimeout = ARTWORK_CONNECT_TIMEOUT_MS
                conn.readTimeout = ARTWORK_READ_TIMEOUT_MS
                conn.requestMethod = "GET"
                conn.setRequestProperty("Accept", "image/*")
                val code = conn.responseCode
                if (code in 300..399) {
                    val location = conn.getHeaderField("Location")?.trim() ?: return null
                    if (hop == MAX_ARTWORK_REDIRECTS) return null
                    currentUrl = URL(URL(currentUrl), location).toString()
                    continue
                }
                if (code !in 200..299) return null
                val contentLength = conn.contentLengthLong
                if (contentLength > MAX_ARTWORK_DOWNLOAD_BYTES) return null

                val rawBytes = conn.inputStream.use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        total += read
                        if (total > MAX_ARTWORK_DOWNLOAD_BYTES) return null
                        out.write(buf, 0, read)
                    }
                    out.toByteArray()
                }
                if (rawBytes.isEmpty()) return null
                return decodeBytesToBoundedJpeg(rawBytes)
            } finally {
                conn.disconnect()
            }
        }
        return null
    }

    private fun decodeBytesToBoundedJpeg(raw: ByteArray): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val opts = BitmapFactory.Options().apply {
            inSampleSize = computeInSampleSize(bounds.outWidth, bounds.outHeight, MAX_ARTWORK_DIM)
        }
        val decoded = BitmapFactory.decodeByteArray(raw, 0, raw.size, opts) ?: return null
        return compressBoundedBitmap(decoded)
    }

    private fun computeInSampleSize(width: Int, height: Int, maxDim: Int): Int {
        var sample = 1
        while (width / sample > maxDim || height / sample > maxDim) {
            sample *= 2
        }
        return sample
    }

    private fun compressBoundedBitmap(decoded: Bitmap): ByteArray? {
        var working = decoded
        try {
            val maxSide = maxOf(working.width, working.height)
            if (maxSide > MAX_ARTWORK_DIM) {
                val scale = MAX_ARTWORK_DIM.toFloat() / maxSide.toFloat()
                val targetW = (working.width * scale).toInt().coerceAtLeast(1)
                val targetH = (working.height * scale).toInt().coerceAtLeast(1)
                val scaled = Bitmap.createScaledBitmap(working, targetW, targetH, true)
                if (scaled !== working) {
                    working.recycle()
                    working = scaled
                }
            }
            val out = ByteArrayOutputStream()
            return if (working.compress(Bitmap.CompressFormat.JPEG, 88, out)) {
                out.toByteArray()
            } else {
                null
            }
        } finally {
            if (!working.isRecycled) {
                working.recycle()
            }
        }
    }

    private fun clearArtworkCache() {
        cachedArtworkSource = null
        cachedArtworkBytes = null
        inFlightArtworkSource = null
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (manager.getNotificationChannel(NOTIFICATION_CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            NOTIFICATION_CHANNEL_ID,
            NOTIFICATION_CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Media playback controls and background audio"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
    }

    private fun requestAudioFocusIfNeeded() {
        if (hasAudioFocus) return
        val manager = audioManager ?: return
        val granted = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build()
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(attrs)
                    .setAcceptsDelayedFocusGain(false)
                    .setWillPauseWhenDucked(false)
                    .setOnAudioFocusChangeListener(audioFocusListener, mainHandler)
                    .build()
                audioFocusRequest = req
                manager.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            } else {
                @Suppress("DEPRECATION")
                manager.requestAudioFocus(
                    audioFocusListener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN,
                ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            }
        } catch (_: Throwable) {
            false
        }
        hasAudioFocus = granted
    }

    private fun abandonAudioFocus() {
        val manager = audioManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                audioFocusRequest?.let { manager.abandonAudioFocusRequest(it) }
                audioFocusRequest = null
            } else {
                @Suppress("DEPRECATION")
                manager.abandonAudioFocus(audioFocusListener)
            }
        } catch (_: Throwable) {
            // Ignore audio focus abandonment failures during teardown.
        }
        hasAudioFocus = false
        resumeOnFocusGain = false
        isDucked = false
    }

    private fun registerBecomingNoisyReceiver() {
        if (noisyReceiverRegistered) return
        try {
            ContextCompat.registerReceiver(
                this,
                becomingNoisyReceiver,
                IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            noisyReceiverRegistered = true
        } catch (_: Throwable) {
            // Ignore receiver registration quirks.
        }
    }

    private fun unregisterBecomingNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        noisyReceiverRegistered = false
        try {
            unregisterReceiver(becomingNoisyReceiver)
        } catch (_: Throwable) {
            // Receiver may already be unregistered.
        }
    }

    private fun createLaunchActivityIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getActivity(this, REQ_LAUNCH, intent, flags)
    }

    private fun shutdownService() {
        releaseAllResources()
        stopSelf()
    }

    private fun releaseAllResources() {
        isReleased = true
        if (runningServiceRef?.get() === this) {
            runningServiceRef = null
        }
        artworkGeneration.incrementAndGet()
        unregisterBecomingNoisyReceiver()
        abandonAudioFocus()

        bridgePlayer?.clearSession()

        mediaSession?.let { session ->
            try {
                removeSession(session)
            } catch (_: Throwable) {
            }
            try {
                session.release()
            } catch (_: Throwable) {
            }
        }
        mediaSession = null
        bridgePlayer = null

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {
        }

        try {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            manager?.cancel(NOTIFICATION_ID)
        } catch (_: Throwable) {
        }

        try {
            artworkExecutor.shutdownNow()
        } catch (_: Throwable) {
        }

        clearArtworkCache()
    }
}
