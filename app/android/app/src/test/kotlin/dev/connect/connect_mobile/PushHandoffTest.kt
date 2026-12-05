package dev.connect.connect_mobile

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import org.junit.Assert.*
import org.junit.Test

class PushHandoffTest {
    @Test
    fun callbackWaitsUntilPresentationFinishes() {
        val executor = Executors.newSingleThreadExecutor()
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val finished = CountDownLatch(1)
        val returned = AtomicBoolean(false)
        val result = AtomicBoolean(false)
        val handoff =
            PushHandoff(
                { false },
                {
                    executor.execute(it)
                    true
                },
                {},
            )
        val caller = Thread {
            result.set(
                handoff.run {
                    entered.countDown()
                    release.await()
                    finished.countDown()
                }
            )
            returned.set(true)
        }
        try {
            caller.start()
            assertTrue(entered.await(1, TimeUnit.SECONDS))
            assertFalse(returned.get())
            release.countDown()
            caller.join(1000)
            assertEquals(0L, finished.count)
            assertTrue(returned.get())
            assertTrue(result.get())
        } finally {
            release.countDown()
            caller.join(1000)
            executor.shutdownNow()
        }
    }

    @Test
    fun timedOutNotificationCannotRunLater() {
        var pending: Runnable? = null
        val presented = AtomicBoolean(false)
        val handoff =
            PushHandoff(
                { false },
                {
                    pending = it
                    true
                },
                {},
            )
        assertFalse(handoff.run(10) { presented.set(true) })
        pending!!.run()
        assertFalse(presented.get())
    }

    @Test
    fun mainThreadDoesNotWaitOnItself() {
        var presented = false
        val handoff =
            PushHandoff(
                { true },
                {
                    fail("must not post to itself")
                    false
                },
                {},
            )
        assertTrue(handoff.run { presented = true })
        assertTrue(presented)
    }

    @Test
    fun failuresAreContained() {
        val handoff = PushHandoff({ true }, { false }, {})
        assertFalse(handoff.run { throw IllegalStateException("synthetic failure") })
        assertFalse(PushHandoff({ false }, { false }, {}).run {})
    }
}
