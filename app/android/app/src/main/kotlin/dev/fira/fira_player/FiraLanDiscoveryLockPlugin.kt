// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Holds a non-reference-counted [WifiManager.MulticastLock] while Dart performs
 * mDNS / SSDP / DLNA LAN discovery (`dev.fira.player/lan_discovery`).
 *
 * Fails soft (returns `false`) when Wi-Fi or permission is unavailable so LAN
 * discovery continues uninterrupted, and deterministically releases the lock on
 * [detach] / Activity destruction.
 */
class FiraLanDiscoveryLockPlugin(
    private val applicationContext: Context,
) {
    private var channel: MethodChannel? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    fun attach(flutterEngine: FlutterEngine) {
        detach()
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME,
        ).also { ch ->
            ch.setMethodCallHandler(::handleMethodCall)
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        releaseLock()
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "acquire" -> result.success(acquireLock())
            "release" -> {
                releaseLock()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun acquireLock(): Boolean = try {
        val lock = multicastLock ?: run {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            wifi?.createMulticastLock(MULTICAST_LOCK_TAG)?.also {
                it.setReferenceCounted(false)
                multicastLock = it
            }
        }
        if (lock != null && !lock.isHeld) {
            lock.acquire()
        }
        lock?.isHeld == true
    } catch (_: Throwable) {
        false
    }

    private fun releaseLock() {
        try {
            multicastLock?.let { lock ->
                if (lock.isHeld) {
                    lock.release()
                }
            }
        } catch (_: Throwable) {
            // Best-effort release; Android reclaims locks on process death.
        }
        multicastLock = null
    }

    companion object {
        const val CHANNEL_NAME = "dev.fira.player/lan_discovery"
        const val MULTICAST_LOCK_TAG = "FiraLanDiscovery"
    }
}
