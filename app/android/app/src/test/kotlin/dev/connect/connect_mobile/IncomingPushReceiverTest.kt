package dev.connect.connect_mobile

import android.app.Notification
import android.app.NotificationManager
import com.google.firebase.messaging.RemoteMessage
import java.time.Instant
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** Native receiver tests, without an Activity, Flutter or Firebase network setup. */
@RunWith(RobolectricTestRunner::class)
@Config(application = ConnectApplication::class, manifest = Config.NONE, sdk = [33])
class IncomingPushReceiverTest {
    private lateinit var app: ConnectApplication
    private lateinit var notifications: NotificationManager
    private lateinit var receiver: IncomingPushService
    private val callId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"

    @Before
    fun setup() {
        app = RuntimeEnvironment.getApplication() as ConnectApplication
        notifications = app.getSystemService(NotificationManager::class.java)
        shadowOf(notifications).setNotificationsEnabled(true)
        receiver = Robolectric.buildService(IncomingPushService::class.java).create().get()
    }

    private fun message(kind: String = "incoming_call", expired: Boolean = false) =
        RemoteMessage.Builder("synthetic-receiver")
            .setData(
                mapOf(
                    "kind" to kind,
                    "call_id" to callId,
                    "deadline" to
                        Instant.ofEpochMilli(
                                System.currentTimeMillis() + if (expired) -1000 else 30000
                            )
                            .toString(),
                )
            )
            .build()

    @Test
    fun coldReceiverPostsActionableCallWithoutStartingFlutterOrAudio() {
        receiver.onMessageReceived(message())
        val notification = shadowOf(notifications).getNotification(CallSystem.INCOMING_ID)
        assertNotNull(notification)
        assertEquals("Connect", notification.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
        assertEquals(Notification.CATEGORY_CALL, notification.category)
        assertEquals(IncomingCallChannel.ID, notification.channelId)
        assertNotNull(notification.contentIntent)
        assertNotNull(notification.fullScreenIntent)
        assertTrue(notification.actions.size >= 2)
        assertNull(app.audio)
        assertNull(shadowOf(app).nextStartedActivity)
        assertEquals(1, app.getSharedPreferences("push_diagnostics", 0).getInt("notified", 0))
    }

    @Test
    @Config(sdk = [34])
    fun coldReceiverOffersAnswerAndDeclineWithoutFullScreenPermission() {
        assertFalse(notifications.canUseFullScreenIntent())
        receiver.onMessageReceived(message())
        val notification = shadowOf(notifications).getNotification(CallSystem.INCOMING_ID)
        assertNotNull(notification)
        assertNull(notification.fullScreenIntent)
        assertNull(notification.extras.getString(Notification.EXTRA_TEMPLATE))
        assertEquals(listOf("Decline", "Answer"), notification.actions.map { it.title.toString() })
        assertEquals(IncomingCallChannel.ID, notification.channelId)
        assertEquals(1, app.getSharedPreferences("push_diagnostics", 0).getInt("notified", 0))

        val answer = notification.actions.last().actionIntent
        assertTrue(app.calls.intent(shadowOf(answer).savedIntent))
        assertEquals("answer", app.calls.takeAction()?.get("action"))
        assertNull(app.audio)
    }

    @Test
    fun signalingReadyDoesNotClearAnIncomingAlertBeforeTheInviteArrives() {
        receiver.onMessageReceived(message())
        app.calls.clearStalePushAlert()
        assertNotNull(shadowOf(notifications).getNotification(CallSystem.INCOMING_ID))
        receiver.onMessageReceived(message(kind = "call_ended"))
        assertNull(shadowOf(notifications).getNotification(CallSystem.INCOMING_ID))
        assertNull(app.audio)
    }

    @Test
    fun notificationOpenCannotOverwriteAnExplicitAnswer() {
        receiver.onMessageReceived(message())
        val notification = shadowOf(notifications).getNotification(CallSystem.INCOMING_ID)
        val answer = notification.actions.first { it.title.toString().contains("Answer", ignoreCase = true) }
        assertTrue(app.calls.intent(shadowOf(answer.actionIntent).savedIntent))
        assertTrue(app.calls.intent(shadowOf(notification.contentIntent).savedIntent))
        assertEquals("answer", app.calls.takeAction()?.get("action"))
        assertNull(app.calls.takeAction())
        assertNull(app.audio)
    }

    @Test
    fun explicitEndWinsAndForgedAnswerCannotEnterTheMailbox() {
        receiver.onMessageReceived(message())
        val notification = shadowOf(notifications).getNotification(CallSystem.INCOMING_ID)
        val answer = notification.actions.first { it.title.toString().contains("Answer", ignoreCase = true) }
        val end = notification.actions.first { !it.title.toString().contains("Answer", ignoreCase = true) }
        val forged = android.content.Intent(shadowOf(answer.actionIntent).savedIntent)
            .putExtra("action_nonce", "not-the-private-notification-nonce")
        assertFalse(app.calls.intent(forged))
        assertNull(app.calls.takeAction())
        assertTrue(app.calls.intent(shadowOf(answer.actionIntent).savedIntent))
        assertTrue(app.calls.intent(shadowOf(end.actionIntent).savedIntent))
        assertTrue(app.calls.intent(shadowOf(notification.contentIntent).savedIntent))
        assertEquals("end", app.calls.takeAction()?.get("action"))
        assertNull(app.audio)
    }

    @Test
    fun disabledNotificationsAreReportedWithoutAnUnseenCall() {
        shadowOf(notifications).setNotificationsEnabled(false)
        receiver.onMessageReceived(message())
        assertNull(shadowOf(notifications).getNotification(CallSystem.INCOMING_ID))
        assertEquals(
            1,
            app.getSharedPreferences("push_diagnostics", 0).getInt("notifications_disabled", 0),
        )
        assertNull(app.audio)
    }

    @Test
    fun expiredWakeupDoesNotRing() {
        receiver.onMessageReceived(message(expired = true))
        assertNull(shadowOf(notifications).getNotification(CallSystem.INCOMING_ID))
        assertEquals(1, app.getSharedPreferences("push_diagnostics", 0).getInt("expired", 0))
    }

    @Test
    fun cancellationClearsColdNotificationAndBlocksLateWakeup() {
        receiver.onMessageReceived(message())
        receiver.onMessageReceived(message(kind = "call_ended"))
        receiver.onMessageReceived(message())
        assertNull(shadowOf(notifications).getNotification(CallSystem.INCOMING_ID))
        assertNull(app.audio)
    }

    @Test
    fun rejectedReceiptClearsOnlyUnverifiedHintAndBlocksDuplicate() {
        receiver.onMessageReceived(message())
        app.calls.cancelUnverifiedHint(callId)
        receiver.onMessageReceived(message())
        assertNull(shadowOf(notifications).getNotification(CallSystem.INCOMING_ID))
        assertNull(app.audio)
    }

    @Test
    fun outgoingNotificationDistinguishesCallingFromConfirmedRinging() {
        val call =
            SystemCall(
                callId,
                "alice",
                "0123456789",
                false,
                "ringing",
                System.currentTimeMillis() + 30000,
            )
        assertEquals(
            "Calling…",
            app.calls.notification(call).extras.getCharSequence(Notification.EXTRA_TEXT),
        )
        assertEquals(
            "Ringing…",
            app.calls
                .notification(call.copy(alerted = true))
                .extras
                .getCharSequence(Notification.EXTRA_TEXT),
        )
        assertNull(app.audio)
    }
}
