package dev.fira.fira_player

import android.annotation.SuppressLint
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import okhttp3.ConnectionPool
import okhttp3.OkHttpClient
import okhttp3.Protocol
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

/**
 * Process-wide pooled [OkHttpClient] holder for Media3 HTTP/2 & HTTP/1.1 streaming.
 *
 * Uses strict TLS verification by default and derives a shared-pool client with
 * custom trust manager ONLY when the user explicitly enabled `allowInsecureTls`
 * for a self-signed LAN/NAS media server.
 */
@OptIn(UnstableApi::class)
internal object FiraMedia3HttpClientHolder {
    private const val CONNECT_TIMEOUT_SEC = 15L
    private const val READ_TIMEOUT_SEC = 20L
    private const val WRITE_TIMEOUT_SEC = 20L

    private val sharedConnectionPool = ConnectionPool(8, 5, TimeUnit.MINUTES)

    private val standardClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectionPool(sharedConnectionPool)
            .protocols(listOf(Protocol.HTTP_2, Protocol.HTTP_1_1))
            .connectTimeout(CONNECT_TIMEOUT_SEC, TimeUnit.SECONDS)
            .readTimeout(READ_TIMEOUT_SEC, TimeUnit.SECONDS)
            .writeTimeout(WRITE_TIMEOUT_SEC, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .retryOnConnectionFailure(true)
            .build()
    }

    private val insecureTlsClient: OkHttpClient by lazy {
        @SuppressLint("CustomX509TrustManager", "TrustAllX509TrustManager")
        val trustAllManager = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        }
        val sslContext = SSLContext.getInstance("TLS").apply {
            init(null, arrayOf<TrustManager>(trustAllManager), SecureRandom())
        }
        @SuppressLint("BadHostnameVerifier")
        val trustAllHostnameVerifier = HostnameVerifier { _, _ -> true }

        standardClient.newBuilder()
            .sslSocketFactory(sslContext.socketFactory, trustAllManager)
            .hostnameVerifier(trustAllHostnameVerifier)
            .build()
    }

    fun client(allowInsecureTls: Boolean): OkHttpClient =
        if (allowInsecureTls) insecureTlsClient else standardClient

    fun createDataSourceFactory(
        headers: Map<String, String>,
        allowInsecureTls: Boolean = false,
    ): OkHttpDataSource.Factory {
        val factory = OkHttpDataSource.Factory(client(allowInsecureTls))
        if (headers.isNotEmpty()) {
            factory.setDefaultRequestProperties(headers)
        }
        return factory
    }
}
