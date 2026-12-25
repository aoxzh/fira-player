package dev.fira.fira_player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.view.KeyEvent
import androidx.core.content.ContextCompat
import java.io.File
import java.lang.ref.WeakReference

/**
 * Foreground MediaPlayback Service powered purely by Android framework
 * [MediaSession] + [Notification.MediaStyle] (API 24+ through Android 16,
 * zero extra Maven/Gradle dependencies).
 *
 * Responsibilities:
 * - Keeps background audio playback alive when `backgroundAudioEnabled == true`.
 * - Publishes lock-screen, Quick Settings media card, Bluetooth AVRCP, and
 *   Android Auto transport controls.
 * - Manages [AudioFocusRequest] (ducking on transient duck, pause/resume on
 *   transient loss, pause on permanent loss) and [AudioManager.ACTION_AUDIO_BECOMING_NOISY]
 *   (headphones unplugged).
 * - Forwards transport callbacks back to Flutter over `dev.fira.player/media_session`.
 */
class FiraMediaPlaybackService : Service() {

    data class SessionSnapshot(
        val active: Boolean = false,
        val title: String = "Fira Player",
        val subtitle: String = "",
        val durationMs: Long = 0L,
        val artworkPath: String? = null,
        val backgroundAudioEnabled: Boolean = true,
        val isPlaying: Boolean = false,
        val positionMs: Long = 0L,
        val speed: Float = 1.0f,
        val canSkipNext: Boolean = false,
        val canSkipPrev: Boolean = false,
    )

    companion object {
        private const val NOTIFICATION_CHANNEL_ID = "fira_media_playback"
        private const val NOTIFICATION_CHANNEL_NAME = "Media Playback"
        private const val NOTIFICATION_ID = 9411
        private const val SEEK_STEP_MS = 10_000L
        private const val MAX_ARTWORK_DIM = 512

        private const val ACTION_SYNC = "dev.fira.player.media.SYNC"
        private const val ACTION_STOP_SERVICE = "dev.fira.player.media.STOP_SERVICE"
        private const val ACTION_CTRL_PLAY = "dev.fira.player.media.PLAY"
        private const val ACTION_CTRL_PAUSE = "dev.fira.player.media.PAUSE"
        private const val ACTION_CTRL_TOGGLE = "dev.fira.player.media.TOGGLE"
        private const val ACTION_CTRL_REWIND = "dev.fira.player.media.REWIND"
        private const val ACTION_CTRL_FORWARD = "dev.fira.player.media.FORWARD"
        private const val ACTION_CTRL_NEXT = "dev.fira.player.media.NEXT"
        private const val ACTION_CTRL_PREV = "dev.fira.player.media.PREV"
        private const val ACTION_CTRL_STOP = "dev.fira.player.media.STOP"

        private const val REQ_LAUNCH = 2000
        private const val REQ_PREV = 2001
        private const val REQ_REWIND = 2002
        private const val REQ_PLAY_PAUSE = 2003
        private const val REQ_FORWARD = 2004
        private const val REQ_NEXT = 2005
        private const val REQ_STOP = 2006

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

        fun setBackgroundAudioEnabled(context: Context, enabled: Boolean): Boolean {
            synchronized(lock) {
                snapshot = snapshot.copy(backgroundAudioEnabled = enabled)
            }
            runningServiceRef?.get()?.let { svc ->
                mainHandler.post { svc.applySnapshot(snapshot) }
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
        ): Boolean {
            val cleanTitle = title.trim().ifEmpty { "Fira Player" }
            val next = SessionSnapshot(
                active = true,
                title = cleanTitle,
                subtitle = subtitle?.trim().orEmpty(),
                durationMs = durationMs.coerceAtLeast(0L),
                artworkPath = artworkPath?.trim()?.takeIf { it.isNotEmpty() },
                backgroundAudioEnabled = backgroundAudioEnabled,
                isPlaying = isPlaying,
                positionMs = positionMs.coerceAtLeast(0L),
                speed = if (speed.isFinite() && speed > 0f) speed else 1.0f,
                canSkipNext = canSkipNext,
                canSkipPrev = canSkipPrev,
            )
            synchronized(lock) {
                snapshot = next
            }
            val running = runningServiceRef?.get()
            if (running != null) {
                mainHandler.post { running.applySnapshot(next) }
                return true
            }
            return startServiceCompat(context.applicationContext, ACTION_SYNC)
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
                    backgroundAudioEnabled = backgroundAudioEnabled ?: cur.backgroundAudioEnabled,
                )
                snapshot = updated
            }
            val running = runningServiceRef?.get()
            if (running != null) {
                mainHandler.post { running.applySnapshot(updated) }
                return true
            }
            return startServiceCompat(context.applicationContext, ACTION_SYNC)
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

        private fun startServiceCompat(context: Context, action: String): Boolean {
            val intent = Intent(context, FiraMediaPlaybackService::class.java).apply {
                this.action = action
            }
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ContextCompat.startForegroundService(context, intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (_: Throwable) {
                // On Android 12+ ForegroundServiceStartNotAllowedException may fire if
                // started while already backgrounded; degrade gracefully.
                try {
                    context.startService(intent)
                    true
                } catch (_: Throwable) {
                    false
                }
            }
        }
    }

    private var mediaSession: MediaSession? = null
    private var audioManager: AudioManager? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus: Boolean = false
    private var resumeOnFocusGain: Boolean = false
    private var isDucked: Boolean = false
    private var isForeground: Boolean = false
    private var noisyReceiverRegistered: Boolean = false

    private var cachedArtworkPath: String? = null
    private var cachedArtworkBitmap: Bitmap? = null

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
        initMediaSession()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP_SERVICE -> {
                shutdownService()
                return START_NOT_STICKY
            }

            ACTION_CTRL_PLAY -> dispatchAction("play")
            ACTION_CTRL_PAUSE -> dispatchAction("pause")
            ACTION_CTRL_TOGGLE -> dispatchAction("togglePlayPause")
            ACTION_CTRL_REWIND -> dispatchAction("seekRelative", mapOf("offsetMs" to -SEEK_STEP_MS))
            ACTION_CTRL_FORWARD -> dispatchAction("seekRelative", mapOf("offsetMs" to SEEK_STEP_MS))
            ACTION_CTRL_NEXT -> dispatchAction("next")
            ACTION_CTRL_PREV -> dispatchAction("previous")
            ACTION_CTRL_STOP -> {
                dispatchAction("stop")
                shutdownService()
                return START_NOT_STICKY
            }
        }

        val current = snapshot
        if (!current.active) {
            shutdownService()
            return START_NOT_STICKY
        }

        applySnapshot(current)
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        val current = snapshot
        if (!current.active || !current.backgroundAudioEnabled || !current.isPlaying) {
            shutdownService()
        }
    }

    override fun onDestroy() {
        releaseAllResources()
        if (runningServiceRef?.get() === this) {
            runningServiceRef = null
        }
        super.onDestroy()
    }

    private fun initMediaSession() {
        val session = MediaSession(this, "FiraMediaPlaybackSession")
        session.setSessionActivity(createLaunchActivityIntent())
        session.setCallback(
            object : MediaSession.Callback() {
                override fun onPlay() {
                    dispatchAction("play")
                }

                override fun onPause() {
                    resumeOnFocusGain = false
                    dispatchAction("pause")
                }

                override fun onSeekTo(pos: Long) {
                    dispatchAction("seekTo", mapOf("positionMs" to pos.coerceAtLeast(0L)))
                }

                override fun onSkipToNext() {
                    dispatchAction("next")
                }

                override fun onSkipToPrevious() {
                    dispatchAction("previous")
                }

                override fun onFastForward() {
                    dispatchAction("seekRelative", mapOf("offsetMs" to SEEK_STEP_MS))
                }

                override fun onRewind() {
                    dispatchAction("seekRelative", mapOf("offsetMs" to -SEEK_STEP_MS))
                }

                override fun onStop() {
                    dispatchAction("stop")
                    shutdownService()
                }

                override fun onMediaButtonEvent(mediaButtonIntent: Intent): Boolean {
                    val keyEvent: KeyEvent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        mediaButtonIntent.getParcelableExtra(Intent.EXTRA_KEY_EVENT, KeyEvent::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        mediaButtonIntent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
                    }
                    if (keyEvent != null && keyEvent.action == KeyEvent.ACTION_DOWN) {
                        when (keyEvent.keyCode) {
                            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                            KeyEvent.KEYCODE_HEADSETHOOK,
                            -> {
                                dispatchAction("togglePlayPause")
                                return true
                            }

                            KeyEvent.KEYCODE_MEDIA_PLAY -> {
                                dispatchAction("play")
                                return true
                            }

                            KeyEvent.KEYCODE_MEDIA_PAUSE -> {
                                resumeOnFocusGain = false
                                dispatchAction("pause")
                                return true
                            }

                            KeyEvent.KEYCODE_MEDIA_NEXT -> {
                                dispatchAction("next")
                                return true
                            }

                            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> {
                                dispatchAction("previous")
                                return true
                            }

                            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                                dispatchAction("seekRelative", mapOf("offsetMs" to SEEK_STEP_MS))
                                return true
                            }

                            KeyEvent.KEYCODE_MEDIA_REWIND -> {
                                dispatchAction("seekRelative", mapOf("offsetMs" to -SEEK_STEP_MS))
                                return true
                            }

                            KeyEvent.KEYCODE_MEDIA_STOP -> {
                                dispatchAction("stop")
                                shutdownService()
                                return true
                            }
                        }
                    }
                    return super.onMediaButtonEvent(mediaButtonIntent)
                }
            },
        )
        session.isActive = true
        mediaSession = session
    }

    private fun applySnapshot(state: SessionSnapshot) {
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

        val session = mediaSession ?: run {
            initMediaSession()
            mediaSession
        } ?: return

        val artwork = resolveArtworkBitmap(state.artworkPath)

        val metadataBuilder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, state.title)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, state.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, state.subtitle)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, state.subtitle)
            .putLong(
                MediaMetadata.METADATA_KEY_DURATION,
                if (state.durationMs > 0L) state.durationMs else -1L,
            )
        if (artwork != null) {
            metadataBuilder
                .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, artwork)
                .putBitmap(MediaMetadata.METADATA_KEY_ART, artwork)
        }
        session.setMetadata(metadataBuilder.build())

        var supportedActions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_STOP or
            PlaybackState.ACTION_SEEK_TO or
            PlaybackState.ACTION_REWIND or
            PlaybackState.ACTION_FAST_FORWARD
        if (state.canSkipNext) {
            supportedActions = supportedActions or PlaybackState.ACTION_SKIP_TO_NEXT
        }
        if (state.canSkipPrev) {
            supportedActions = supportedActions or PlaybackState.ACTION_SKIP_TO_PREVIOUS
        }

        val playbackState = PlaybackState.Builder()
            .setActions(supportedActions)
            .setState(
                if (state.isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                state.positionMs.coerceAtLeast(0L),
                if (state.isPlaying) state.speed else 0f,
            )
            .build()
        session.setPlaybackState(playbackState)
        if (!session.isActive) {
            session.isActive = true
        }

        val notification = buildMediaNotification(session, state, artwork)
        postForegroundOrUpdateNotification(notification, state.isPlaying)
    }

    private fun buildMediaNotification(
        session: MediaSession,
        state: SessionSnapshot,
        artwork: Bitmap?,
    ): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NOTIFICATION_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val smallIconRes = applicationInfo.icon.takeIf { it != 0 }
            ?: android.R.drawable.ic_media_play

        builder
            .setSmallIcon(smallIconRes)
            .setContentTitle(state.title)
            .setContentText(state.subtitle.ifEmpty { null })
            .setContentIntent(createLaunchActivityIntent())
            .setDeleteIntent(createServiceActionIntent(ACTION_CTRL_STOP, REQ_STOP))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(state.isPlaying)
            .setOnlyAlertOnce(true)

        if (artwork != null) {
            builder.setLargeIcon(artwork)
        }

        // Assemble transport actions in logical order:
        // [Previous?] [Rewind -10s] [Play/Pause] [Forward +10s] [Next?]
        var actionIndex = 0
        var prevIdx = -1
        var rewIdx = -1
        var playPauseIdx = -1
        var ffIdx = -1
        var nextIdx = -1

        if (state.canSkipPrev) {
            builder.addAction(
                buildNotificationAction(
                    android.R.drawable.ic_media_previous,
                    "Previous",
                    ACTION_CTRL_PREV,
                    REQ_PREV,
                ),
            )
            prevIdx = actionIndex++
        }

        builder.addAction(
            buildNotificationAction(
                android.R.drawable.ic_media_rew,
                "Rewind 10s",
                ACTION_CTRL_REWIND,
                REQ_REWIND,
            ),
        )
        rewIdx = actionIndex++

        builder.addAction(
            buildNotificationAction(
                if (state.isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (state.isPlaying) "Pause" else "Play",
                if (state.isPlaying) ACTION_CTRL_PAUSE else ACTION_CTRL_PLAY,
                REQ_PLAY_PAUSE,
            ),
        )
        playPauseIdx = actionIndex++

        builder.addAction(
            buildNotificationAction(
                android.R.drawable.ic_media_ff,
                "Forward 10s",
                ACTION_CTRL_FORWARD,
                REQ_FORWARD,
            ),
        )
        ffIdx = actionIndex++

        if (state.canSkipNext) {
            builder.addAction(
                buildNotificationAction(
                    android.R.drawable.ic_media_next,
                    "Next",
                    ACTION_CTRL_NEXT,
                    REQ_NEXT,
                ),
            )
            nextIdx = actionIndex++
        }

        val compactSlots = when {
            prevIdx >= 0 && nextIdx >= 0 -> intArrayOf(prevIdx, playPauseIdx, nextIdx)
            else -> intArrayOf(rewIdx, playPauseIdx, ffIdx)
        }

        val mediaStyle = Notification.MediaStyle()
            .setMediaSession(session.sessionToken)
            .setShowActionsInCompactView(*compactSlots)
        builder.setStyle(mediaStyle)

        return builder.build()
    }

    @Suppress("DEPRECATION")
    private fun buildNotificationAction(
        iconRes: Int,
        title: String,
        action: String,
        requestCode: Int,
    ): Notification.Action {
        val pendingIntent = createServiceActionIntent(action, requestCode)
        return Notification.Action.Builder(iconRes, title, pendingIntent).build()
    }

    private fun postForegroundOrUpdateNotification(notification: Notification, isPlaying: Boolean) {
        try {
            if (!isForeground || isPlaying) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                isForeground = true
            } else {
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                manager?.notify(NOTIFICATION_ID, notification)
            }
        } catch (_: Throwable) {
            // Gracefully handle missing POST_NOTIFICATIONS or Android 12+ foreground limits.
            try {
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                manager?.notify(NOTIFICATION_ID, notification)
            } catch (_: Throwable) {
                // Do not crash playback if system notification manager rejects updates.
            }
        }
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

    private fun resolveArtworkBitmap(path: String?): Bitmap? {
        if (path.isNullOrBlank()) {
            cachedArtworkPath = null
            cachedArtworkBitmap = null
            return null
        }
        if (path == cachedArtworkPath && cachedArtworkBitmap != null) {
            return cachedArtworkBitmap
        }
        val file = File(path)
        if (!file.exists() || !file.isFile) {
            return null
        }
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                return null
            }
            var sampleSize = 1
            while (bounds.outWidth / sampleSize > MAX_ARTWORK_DIM ||
                bounds.outHeight / sampleSize > MAX_ARTWORK_DIM
            ) {
                sampleSize *= 2
            }
            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            val decoded = BitmapFactory.decodeFile(file.absolutePath, decodeOpts)
            cachedArtworkPath = path
            cachedArtworkBitmap = decoded
            decoded
        } catch (_: Throwable) {
            null
        }
    }

    private fun createLaunchActivityIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getActivity(this, REQ_LAUNCH, intent, flags)
    }

    private fun createServiceActionIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, FiraMediaPlaybackService::class.java).apply {
            this.action = action
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getService(this, requestCode, intent, flags)
    }

    private fun shutdownService() {
        releaseAllResources()
        stopSelf()
    }

    private fun releaseAllResources() {
        unregisterBecomingNoisyReceiver()
        abandonAudioFocus()

        mediaSession?.let { session ->
            try {
                session.isActive = false
                session.setCallback(null)
                session.release()
            } catch (_: Throwable) {
                // Ignore teardown exceptions.
            }
        }
        mediaSession = null

        if (isForeground) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                } else {
                    @Suppress("DEPRECATION")
                    stopForeground(true)
                }
            } catch (_: Throwable) {
                // Ignore teardown exceptions.
            }
            isForeground = false
        }

        try {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            manager?.cancel(NOTIFICATION_ID)
        } catch (_: Throwable) {
            // Ignore notification cancel failure.
        }

        cachedArtworkPath = null
        cachedArtworkBitmap = null
    }
}
