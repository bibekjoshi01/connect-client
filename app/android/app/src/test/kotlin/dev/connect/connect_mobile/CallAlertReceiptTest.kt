package dev.connect.connect_mobile

import java.util.concurrent.TimeUnit
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test

class CallAlertReceiptTest {
    private val id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private val proof = "A".repeat(43)

    @Test
    fun postsOnlyCallScopedProofAndDoesNotFollowRedirects() {
        MockWebServer().use { server ->
            server.start()
            val receipts = CallAlertReceipt(server.url("/").toString())
            server.enqueue(MockResponse().setResponseCode(204))
            assertEquals(
                CallAlertReceipt.Outcome.ACCEPTED,
                receipts.confirm(id, proof, System.currentTimeMillis() + 30000),
            )
            val request = server.takeRequest(1, TimeUnit.SECONDS)!!
            assertEquals("POST", request.method)
            assertEquals("/v1/calls/$id/alerted", request.path)
            assertEquals("CallReceipt $proof", request.getHeader("Authorization"))
            assertEquals(0L, request.bodySize)
            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .setHeader("Location", server.url("/must-not-follow"))
            )
            assertEquals(
                CallAlertReceipt.Outcome.UNAVAILABLE,
                receipts.confirm(id, proof, System.currentTimeMillis() + 30000),
            )
            assertEquals(2, server.requestCount)
        }
    }

    @Test
    fun expiredAndInvalidReceiptsNeverReachNetwork() {
        MockWebServer().use { server ->
            server.start()
            val receipts = CallAlertReceipt(server.url("/").toString())
            assertEquals(CallAlertReceipt.Outcome.REJECTED, receipts.confirm(id, proof, 0))
            assertEquals(
                CallAlertReceipt.Outcome.REJECTED,
                receipts.confirm("bad", proof, Long.MAX_VALUE),
            )
            assertEquals(
                CallAlertReceipt.Outcome.REJECTED,
                receipts.confirm(id, "bad", Long.MAX_VALUE),
            )
            assertEquals(0, server.requestCount)
            assertEquals(
                CallAlertReceipt.Outcome.UNAVAILABLE,
                CallAlertReceipt("http://public.invalid").confirm(id, proof, Long.MAX_VALUE),
            )
        }
    }

    @Test
    fun distinguishesCancelledCallsFromTemporaryServerFailureAndBoundsWait() {
        MockWebServer().use { server ->
            server.start()
            val receipts = CallAlertReceipt(server.url("/").toString())
            for (status in listOf(404, 410, 503)) {
                server.enqueue(MockResponse().setResponseCode(status))
                val expected =
                    if (status == 503) CallAlertReceipt.Outcome.UNAVAILABLE
                    else CallAlertReceipt.Outcome.REJECTED
                assertEquals(
                    expected,
                    receipts.confirm(id, proof, System.currentTimeMillis() + 30000),
                )
            }
            server.enqueue(MockResponse().setResponseCode(204).setHeadersDelay(2, TimeUnit.SECONDS))
            val start = System.nanoTime()
            assertEquals(
                CallAlertReceipt.Outcome.UNAVAILABLE,
                receipts.confirm(id, proof, System.currentTimeMillis() + 200),
            )
            assertTrue(TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start) < 1500)
        }
    }
}
