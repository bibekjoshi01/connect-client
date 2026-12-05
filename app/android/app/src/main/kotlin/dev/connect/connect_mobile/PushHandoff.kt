package dev.connect.connect_mobile

import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/** Keep the FCM callback alive until its small native notification task completes. */
internal class PushHandoff(
    private val isCurrentThread: () -> Boolean,
    private val post: (Runnable) -> Boolean,
    private val remove: (Runnable) -> Unit,
) {
    fun run(timeoutMillis: Long = 2500, action: () -> Unit): Boolean {
        if (isCurrentThread()) {
            return try {
                action()
                true
            } catch (_: Exception) {
                false
            }
        }
        val task = FutureTask { action() }
        if (!post(task)) return false
        return try {
            task.get(timeoutMillis, TimeUnit.MILLISECONDS)
            true
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            task.cancel(false)
            remove(task)
            false
        } catch (_: Exception) {
            task.cancel(false)
            remove(task)
            false
        }
    }
}
