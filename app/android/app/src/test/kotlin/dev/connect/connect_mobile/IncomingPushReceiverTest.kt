package dev.connect.connect_mobile

import android.app.Notification
import android.app.NotificationManager
import android.os.PowerManager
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
        val notification = shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID)
        assertNotNull(notification)
        assertEquals("Incoming call", notification.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
        assertEquals(Notification.CATEGORY_CALL, notification.category)
        assertTrue(notification.flags and Notification.FLAG_INSISTENT != 0)
        assertEquals(0, notification.flags and Notification.FLAG_ONLY_ALERT_ONCE)
        assertEquals(IncomingCallChannel.ID, notification.channelId)
        assertNotNull(notification.contentIntent)
        assertNotNull(notification.fullScreenIntent)
        assertTrue(notification.actions.size >= 2)
        assertNull(app.audio)
        assertNull(shadowOf(app).nextStartedActivity)
        assertEquals(1, app.getSharedPreferences("push_diagnostics", 0).getInt("notified", 0))
    }

    @Test
    fun matchingAuthenticatedCallerUsesSavedNameInUnlockedNotification() {
        shadowOf(app.getSystemService(PowerManager::class.java)).setIsInteractive(true)
        val caller = SystemCall(callId, "Saved Contact", "9876543210", true, "ringing", 0)
        assertEquals("notified", app.calls.showPush(message().data, caller))
        val notification = shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID)
        assertEquals("Saved Contact", notification.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
        assertNull(app.audio)
    }

    @Test
    fun pushCannotSupplyCallerName() {
        val other = SystemCall("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", "Other Contact", "9876543210", true, "ringing", 0)
        assertEquals("notified", app.calls.showPush(message().data + ("display_name" to "Push Name"), other))
        val notification = shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID)
        assertEquals("Incoming call", notification.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
    }

    @Test
    @Config(sdk = [34])
    fun coldReceiverOffersAnswerAndDeclineWithoutFullScreenPermission() {
        assertFalse(notifications.canUseFullScreenIntent())
        receiver.onMessageReceived(message())
        val notification = shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID)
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
        assertNotNull(shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID))
        receiver.onMessageReceived(message(kind = "call_ended"))
        assertNull(shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID))
        assertNull(app.audio)
    }

    @Test
    fun coldAnswerCanOpenOverLockWhileAuthenticatedCallIsBeingRestored() {
        receiver.onMessageReceived(message())
        val notification = shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID)
        val answer = notification.actions.first { it.title.toString().contains("Answer", ignoreCase = true) }
        val intent = shadowOf(answer.actionIntent).savedIntent
        assertEquals(CallLaunchActivity::class.java.name, intent.component?.className)
        val restoredSystem = CallSystem(app)
        assertNull(restoredSystem.currentId())
        assertTrue(restoredSystem.canOpenCall(intent))
        assertFalse(restoredSystem.canOpenCall(android.content.Intent(intent).apply { removeExtra("action_nonce") }))
        restoredSystem.showPush(mapOf("call_id" to callId, "kind" to "call_ended"))
        assertFalse(restoredSystem.canOpenCall(intent))
        assertNull(app.audio)
    }

    @Test
    fun notificationOpenCannotOverwriteAnExplicitAnswer() {
        receiver.onMessageReceived(message())
        val notification = shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID)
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
        val notification = shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID)
        val answer = notification.actions.first { it.title.toString().contains("Answer", ignoreCase = true) }
        val end = notification.actions.first { !it.title.toString().contains("Answer", ignoreCase = true) }
        val forged = android.content.Intent(shadowOf(answer.actionIntent).savedIntent)
            .putExtra("action_nonce", "not-the-private-notification-nonce")
        assertFalse(app.calls.intent(forged))
        assertNull(app.calls.takeAction())
        assertTrue(app.calls.intent(shadowOf(answer.actionIntent).savedIntent))
        val decline = end.actionIntent
        assertTrue(decline.isBroadcast)
        assertEquals(CallActionReceiver::class.java.name, shadowOf(decline).savedIntent.component?.className)
        val forgedDecline = android.content.Intent(shadowOf(decline).savedIntent)
            .putExtra("action_nonce", "forged")
        assertFalse(app.calls.notificationEnd(forgedDecline) {})
        assertTrue(app.calls.notificationEnd(shadowOf(decline).savedIntent) {})
        assertFalse(app.calls.intent(shadowOf(notification.contentIntent).savedIntent))
        assertEquals("end", app.calls.takeAction()?.get("action"))
        assertNull(shadowOf(app).nextStartedActivity)
        assertNull(shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID))
        assertNull(app.audio)
    }

    @Test
    fun disabledNotificationsAreReportedWithoutAnUnseenCall() {
        shadowOf(notifications).setNotificationsEnabled(false)
        receiver.onMessageReceived(message())
        assertNull(shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID))
        assertEquals(
            1,
            app.getSharedPreferences("push_diagnostics", 0).getInt("notifications_disabled", 0),
        )
        assertNull(app.audio)
    }

    @Test
    fun expiredWakeupDoesNotRing() {
        receiver.onMessageReceived(message(expired = true))
        assertNull(shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID))
        assertEquals(1, app.getSharedPreferences("push_diagnostics", 0).getInt("expired", 0))
    }

    @Test
    fun cancellationClearsColdNotificationAndBlocksLateWakeup() {
        receiver.onMessageReceived(message())
        receiver.onMessageReceived(message(kind = "call_ended"))
        receiver.onMessageReceived(message())
        assertNull(shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID))
        assertNull(app.audio)
    }

    @Test
    fun cancellationBeforeInviteSurvivesReceiverRestart() {
        receiver.onMessageReceived(message(kind = "call_ended"))
        val restarted = CallSystem(app)
        assertEquals("ignored", restarted.showPush(message().data))
        assertNull(shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID))
        assertEquals(
            "notified",
            restarted.showPush(message().data + ("call_id" to "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")),
        )
        assertNull(app.audio)
    }

    @Test
    fun expiredCancellationIsPrunedOnRestart() {
        val ends = app.getSharedPreferences("call_push_ends", 0)
        ends.edit().putLong(callId, System.currentTimeMillis() - 1000).apply()
        val restarted = CallSystem(app)
        assertFalse(ends.contains(callId))
        assertEquals("notified", restarted.showPush(message().data))
    }

    @Test
    fun cancellationDiscardsPendingColdAnswer() {
        receiver.onMessageReceived(message())
        val notification = shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID)
        val answer = notification.actions.first { it.title.toString().contains("Answer", ignoreCase = true) }
        assertTrue(app.calls.intent(shadowOf(answer.actionIntent).savedIntent))
        receiver.onMessageReceived(message(kind = "call_ended"))
        assertNull(app.calls.takeAction())
        assertFalse(app.calls.canOpenCall(shadowOf(answer.actionIntent).savedIntent))
    }

    @Test
    fun rejectedReceiptClearsOnlyUnverifiedHintAndBlocksDuplicate() {
        receiver.onMessageReceived(message())
        app.calls.cancelUnverifiedHint(callId)
        receiver.onMessageReceived(message())
        assertNull(shadowOf(notifications).getNotification(CallSystem.CALL_NOTIFICATION_ID))
        assertNull(app.audio)
    }

    @Test
    fun visibleIncomingCallUsesQuietServiceNotificationAndCanHandOffToSystemAlert() {
        val call = SystemCall(
            callId, "alice", "0123456789", true, "ringing", System.currentTimeMillis() + 30000,
        )
        val quiet = app.calls.notification(call, forForegroundService = true, inApp = true)
        assertEquals(
            NotificationManager.IMPORTANCE_LOW,
            notifications.getNotificationChannel(quiet.channelId).importance,
        )
        assertNull(quiet.fullScreenIntent)
        assertEquals(0, quiet.flags and Notification.FLAG_INSISTENT)
        assertEquals(2, quiet.actions.size)

        val urgent = app.calls.notification(call, forForegroundService = true)
        assertEquals(IncomingCallChannel.ID, urgent.channelId)
        assertNotNull(urgent.fullScreenIntent)
        assertTrue(urgent.flags and Notification.FLAG_INSISTENT != 0)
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
