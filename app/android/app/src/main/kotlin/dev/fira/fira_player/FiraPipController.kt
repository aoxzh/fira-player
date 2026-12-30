// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.annotation.TargetApi
import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Rational
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import kotlin.math.roundToInt

/**
 * Encapsulates Android Picture-in-Picture (PiP) parameter management, aspect
 * ratio clamping, remote playback action broadcast handling, and Activity PiP
 * transition callbacks.
 */
internal class FiraPipController(
    private val activity: Activity,
    private val surfaceCoordinator: FiraVideoSurfaceCoordinator,
    private val onPipAction: (String) -> Unit,
    private val onPipModeChanged: (Boolean) -> Unit,
) {
    companion object {
        // Android PictureInPictureParams enforces aspect ratio strictly within
        // [1/2.39, 2.39] (~[0.41841004, 2.39]).
        private const val MIN_PIP_ASPECT_RATIO = 0.4185
        private const val MAX_PIP_ASPECT_RATIO = 2.389
        private const val DEFAULT_PIP_ASPECT_WIDTH = 16
        private const val DEFAULT_PIP_ASPECT_HEIGHT = 9
        private const val ACTION_PIP_CONTROL = "dev.fira.player.action.PIP_CONTROL"
        private const val EXTRA_PIP_CONTROL_TYPE = "control_type"
        private const val PIP_CONTROL_REWIND = "rewind"
        private const val PIP_CONTROL_PLAY_PAUSE = "play_pause"
        private const val PIP_CONTROL_FORWARD = "forward"
        private const val PIP_REQ_REWIND = 1001
        private const val PIP_REQ_PLAY_PAUSE = 1002
        private const val PIP_REQ_FORWARD = 1003
    }

    var autoPipEnabled: Boolean = false
        private set

    var pipIsPlaying: Boolean = true

    private var pipAspectWidth: Int = DEFAULT_PIP_ASPECT_WIDTH
    private var pipAspectHeight: Int = DEFAULT_PIP_ASPECT_HEIGHT
    private var pipSourceRectHint: Rect? = null
    private var pipControlReceiver: BroadcastReceiver? = null

    fun isPipSupported(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    fun registerControlReceiver() {
        if (pipControlReceiver != null || !isPipSupported()) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != ACTION_PIP_CONTROL) return
                val controlType = intent.getStringExtra(EXTRA_PIP_CONTROL_TYPE) ?: return
                onPipAction(controlType)
            }
        }
        try {
            ContextCompat.registerReceiver(
                activity,
                receiver,
                IntentFilter(ACTION_PIP_CONTROL),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            pipControlReceiver = receiver
        } catch (_: Throwable) {
        }
    }

    fun unregisterControlReceiver() {
        val receiver = pipControlReceiver ?: return
        pipControlReceiver = null
        try {
            activity.unregisterReceiver(receiver)
        } catch (_: Throwable) {
        }
    }

    fun handleEnterPip(call: MethodCall): Boolean {
        val aspectWidth = call.argument<Number>("aspectWidth")?.toInt()
        val aspectHeight = call.argument<Number>("aspectHeight")?.toInt()
        val playing = call.argument<Boolean>("playing")
        if (playing != null) pipIsPlaying = playing
        parseSourceRectHint(call)?.let { pipSourceRectHint = it }
        return enterPipInternal(aspectWidth, aspectHeight)
    }

    fun handleSetAutoPipEnabled(call: MethodCall): Boolean {
        val enabled = call.argument<Boolean>("enabled") ?: false
        val aspectWidth = call.argument<Number>("aspectWidth")?.toInt()
        val aspectHeight = call.argument<Number>("aspectHeight")?.toInt()
        val playing = call.argument<Boolean>("playing")
        if (playing != null) pipIsPlaying = playing
        if (!enabled) {
            pipSourceRectHint = null
        } else {
            parseSourceRectHint(call)?.let { pipSourceRectHint = it }
        }
        return setAutoPipEnabledInternal(enabled, aspectWidth, aspectHeight)
    }

    fun handleUpdatePlaybackState(call: MethodCall): Boolean {
        val playing = call.argument<Boolean>("playing") ?: true
        val aspectWidth = call.argument<Number>("aspectWidth")?.toInt()
        val aspectHeight = call.argument<Number>("aspectHeight")?.toInt()
        pipIsPlaying = playing
        updatePipAspect(aspectWidth, aspectHeight)
        parseSourceRectHint(call)?.let { pipSourceRectHint = it }
        return refreshPipParamsInternal()
    }

    fun onUserLeaveHint() {
        if (autoPipEnabled &&
            Build.VERSION.SDK_INT in Build.VERSION_CODES.O until Build.VERSION_CODES.S &&
            isPipSupported() &&
            !activity.isInPictureInPictureMode &&
            !activity.isFinishing &&
            !activity.isDestroyed
        ) {
            enterPipInternal(pipAspectWidth, pipAspectHeight)
        }
    }

    fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration?,
    ) {
        surfaceCoordinator.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        onPipModeChanged(isInPictureInPictureMode)
    }

    private fun enterPipInternal(aspectWidth: Int?, aspectHeight: Int?): Boolean {
        if (!isPipSupported()) return false
        registerControlReceiver()
        updatePipAspect(aspectWidth, aspectHeight)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val params = buildPipParams(pipAspectWidth, pipAspectHeight, autoPipEnabled, pipIsPlaying)
                activity.enterPictureInPictureMode(params)
            } else {
                false
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun setAutoPipEnabledInternal(
        enabled: Boolean,
        aspectWidth: Int?,
        aspectHeight: Int?,
    ): Boolean {
        if (!isPipSupported()) {
            autoPipEnabled = false
            return false
        }
        autoPipEnabled = enabled
        updatePipAspect(aspectWidth, aspectHeight)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val params = buildPipParams(pipAspectWidth, pipAspectHeight, autoPipEnabled, pipIsPlaying)
                activity.setPictureInPictureParams(params)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun refreshPipParamsInternal(): Boolean {
        if (!isPipSupported()) return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val params = buildPipParams(pipAspectWidth, pipAspectHeight, autoPipEnabled, pipIsPlaying)
                activity.setPictureInPictureParams(params)
                true
            } else {
                false
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun updatePipAspect(aspectWidth: Int?, aspectHeight: Int?) {
        if (aspectWidth != null && aspectHeight != null && aspectWidth > 0 && aspectHeight > 0) {
            pipAspectWidth = aspectWidth
            pipAspectHeight = aspectHeight
        }
    }

    private fun clampedPipAspectRatio(width: Int, height: Int): Rational {
        val safeW = if (width > 0) width else DEFAULT_PIP_ASPECT_WIDTH
        val safeH = if (height > 0) height else DEFAULT_PIP_ASPECT_HEIGHT
        val raw = safeW.toDouble() / safeH.toDouble()
        if (raw.isFinite() && raw in MIN_PIP_ASPECT_RATIO..MAX_PIP_ASPECT_RATIO) {
            return Rational(safeW, safeH)
        }
        val clamped = if (raw.isFinite()) {
            raw.coerceIn(MIN_PIP_ASPECT_RATIO, MAX_PIP_ASPECT_RATIO)
        } else {
            DEFAULT_PIP_ASPECT_WIDTH.toDouble() / DEFAULT_PIP_ASPECT_HEIGHT.toDouble()
        }
        val scaledNum = (clamped * 1000.0).roundToInt().coerceIn(419, 2389)
        return Rational(scaledNum, 1000)
    }

    private fun parseSourceRectHint(call: MethodCall): Rect? {
        val left = call.argument<Number>("sourceRectLeft")?.toInt()
        val top = call.argument<Number>("sourceRectTop")?.toInt()
        val right = call.argument<Number>("sourceRectRight")?.toInt()
        val bottom = call.argument<Number>("sourceRectBottom")?.toInt()
        if (left != null && top != null && right != null && bottom != null &&
            right > left && bottom > top
        ) {
            return Rect(left, top, right, bottom)
        }
        return null
    }

    @TargetApi(Build.VERSION_CODES.O)
    private fun buildPipParams(
        width: Int,
        height: Int,
        autoEnter: Boolean,
        isPlaying: Boolean = pipIsPlaying,
    ): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(clampedPipAspectRatio(width, height))
            .setActions(buildPipActions(isPlaying))
        pipSourceRectHint?.takeIf { !it.isEmpty }?.let { rect ->
            builder.setSourceRectHint(rect)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnter)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    @TargetApi(Build.VERSION_CODES.O)
    private fun buildPipActions(isPlaying: Boolean): List<RemoteAction> = listOf(
        buildPipRemoteAction(
            iconResId = android.R.drawable.ic_media_rew,
            title = "Rewind 10s",
            controlType = PIP_CONTROL_REWIND,
            requestCode = PIP_REQ_REWIND,
        ),
        buildPipRemoteAction(
            iconResId = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
            title = if (isPlaying) "Pause" else "Play",
            controlType = PIP_CONTROL_PLAY_PAUSE,
            requestCode = PIP_REQ_PLAY_PAUSE,
        ),
        buildPipRemoteAction(
            iconResId = android.R.drawable.ic_media_ff,
            title = "Forward 10s",
            controlType = PIP_CONTROL_FORWARD,
            requestCode = PIP_REQ_FORWARD,
        ),
    )

    @TargetApi(Build.VERSION_CODES.O)
    private fun buildPipRemoteAction(
        iconResId: Int,
        title: String,
        controlType: String,
        requestCode: Int,
    ): RemoteAction {
        val intent = Intent(ACTION_PIP_CONTROL)
            .setPackage(activity.packageName)
            .putExtra(EXTRA_PIP_CONTROL_TYPE, controlType)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pending = PendingIntent.getBroadcast(activity, requestCode, intent, flags)
        return RemoteAction(
            Icon.createWithResource(activity, iconResId),
            title,
            title,
            pending,
        )
    }
}
