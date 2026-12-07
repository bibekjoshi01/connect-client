package dev.connect.connect_mobile

import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import okhttp3.Call
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** A short-lived presentation receipt, never an account credential or call action. */
internal class CallAlertReceipt(
    origin: String,
    private val calls: Call.Factory = client,
    private val now: () -> Long = System::currentTimeMillis,
) {
    enum class Outcome {
        ACCEPTED,
        REJECTED,
        UNAVAILABLE,
    }

    private val origin =
        origin.toHttpUrlOrNull()?.takeIf {
            (it.isHttps || it.host in setOf("localhost", "127.0.0.1", "::1", "10.0.2.2")) &&
                it.username.isEmpty() &&
                it.password.isEmpty() &&
                it.encodedPath == "/" &&
                it.query == null &&
                it.fragment == null
        }
    private val slots = Semaphore(2)

    fun confirm(id: String, token: String, deadline: Long): Outcome {
        val base = origin ?: return Outcome.UNAVAILABLE
        if (
            !CallSystem.validId(id) ||
                !Regex("[A-Za-z0-9_-]{43}").matches(token) ||
                deadline <= now()
        )
            return Outcome.REJECTED
        if (!slots.tryAcquire()) return Outcome.UNAVAILABLE
        try {
            val request =
                Request.Builder()
                    .url(base.newBuilder().addPathSegments("v1/calls/$id/alerted").build())
                    .header("Authorization", "CallReceipt $token")
                    .header("Accept", "application/json")
                    .post(ByteArray(0).toRequestBody(null))
                    .build()
            val call = calls.newCall(request)
            call
                .timeout()
                .timeout(minOf(3000L, deadline - now()).coerceAtLeast(1), TimeUnit.MILLISECONDS)
            return call.execute().use {
                when (it.code) {
                    204 -> Outcome.ACCEPTED
                    404,
                    410 -> Outcome.REJECTED
                    else -> Outcome.UNAVAILABLE
                }
            }
        } catch (_: Exception) {
            return Outcome.UNAVAILABLE
        } finally {
            slots.release()
        }
    }

    companion object {
        private val client: OkHttpClient by lazy {
            OkHttpClient.Builder()
                .connectTimeout(1500, TimeUnit.MILLISECONDS)
                .readTimeout(1500, TimeUnit.MILLISECONDS)
                .writeTimeout(1500, TimeUnit.MILLISECONDS)
                .callTimeout(3000, TimeUnit.MILLISECONDS)
                .followRedirects(false)
                .followSslRedirects(false)
                .retryOnConnectionFailure(false)
                .build()
        }
    }
}
