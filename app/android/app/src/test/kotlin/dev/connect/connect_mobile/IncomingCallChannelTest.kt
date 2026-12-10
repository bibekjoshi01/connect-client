package dev.connect.connect_mobile

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.util.ReflectionHelpers

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, manifest = Config.NONE, sdk = [33])
class IncomingCallChannelTest {
    private lateinit var app: Application
    private lateinit var manager: NotificationManager

    @Before
    fun setup() {
        app = RuntimeEnvironment.getApplication()
        manager = app.getSystemService(NotificationManager::class.java)
    }

    private fun legacy(): NotificationChannel =
        NotificationChannel(IncomingCallChannel.LEGACY_ID, "Incoming calls", NotificationManager.IMPORTANCE_HIGH)
            .apply {
                setSound(
                    ConnectRingtoneProvider.soundUri(app.packageName),
                    AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build(),
                )
                enableVibration(true)
            }

    @Test
    fun newInstallsUseThePhoneCallRingtoneAndRingtoneAudioUsage() {
        val id = IncomingCallChannel.create(app)
        val channel = manager.getNotificationChannel(id)
        assertEquals(IncomingCallChannel.ID, id)
        assertEquals(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE), channel.sound)
        assertEquals(AudioAttributes.USAGE_NOTIFICATION_RINGTONE, channel.audioAttributes.usage)
        assertTrue(channel.shouldVibrate())
        assertEquals(NotificationManager.IMPORTANCE_HIGH, channel.importance)
    }

    @Test
    fun untouchedBundledDefaultMigratesOnceWithoutCreatingDuplicateChannels() {
        manager.createNotificationChannel(legacy())
        assertEquals(IncomingCallChannel.ID, IncomingCallChannel.create(app))
        assertNull(manager.getNotificationChannel(IncomingCallChannel.LEGACY_ID))
        assertEquals(IncomingCallChannel.ID, IncomingCallChannel.create(app))
        assertEquals(1, manager.notificationChannels.size)
    }

    private fun assertPreserved(choice: NotificationChannel) {
        manager.createNotificationChannel(choice)
        assertEquals(IncomingCallChannel.LEGACY_ID, IncomingCallChannel.create(app))
        assertNull(manager.getNotificationChannel(IncomingCallChannel.ID))
        val retained = manager.getNotificationChannel(IncomingCallChannel.LEGACY_ID)
        assertEquals(choice.sound, retained.sound)
        assertEquals(choice.importance, retained.importance)
        assertEquals(choice.shouldVibrate(), retained.shouldVibrate())
    }

    @Test
    fun customRingtoneIsPreserved() {
        assertPreserved(legacy().apply { setSound(Uri.parse("content://media/external/audio/media/42"), audioAttributes) })
    }

    @Test
    fun silentRingtoneIsPreserved() {
        assertPreserved(legacy().apply { setSound(null, audioAttributes) })
    }

    @Test
    fun blockedCallsAreNotReenabledByMigration() {
        assertPreserved(legacy().apply { importance = NotificationManager.IMPORTANCE_NONE })
    }

    @Test
    fun loweredImportanceIsPreserved() {
        assertPreserved(legacy().apply { importance = NotificationManager.IMPORTANCE_LOW })
    }

    @Test
    fun disabledVibrationIsPreserved() {
        assertPreserved(legacy().apply { enableVibration(false) })
    }

    @Test
    fun customVibrationIsPreserved() {
        assertPreserved(legacy().apply { vibrationPattern = longArrayOf(0, 100, 200, 100) })
    }

    @Test
    fun explicitlyChosenOldBundledToneIsPreserved() {
        val choice = legacy()
        // Android records the user's sound choice in USER_LOCKED_SOUND (0x20).
        ReflectionHelpers.setField(choice, "mUserLockedFields", 0x20)
        assertTrue(choice.hasUserSetSound())
        manager.createNotificationChannel(choice)
        assertEquals(IncomingCallChannel.LEGACY_ID, IncomingCallChannel.create(app))
        assertNull(manager.getNotificationChannel(IncomingCallChannel.ID))
    }

    @Test
    fun existingDefaultChannelKeepsItsCurrentSilentSetting() {
        val silent = NotificationChannel(IncomingCallChannel.ID, "Incoming Calls", NotificationManager.IMPORTANCE_HIGH)
        silent.setSound(null, null)
        manager.createNotificationChannel(silent)
        assertEquals(IncomingCallChannel.ID, IncomingCallChannel.create(app))
        assertNull(manager.getNotificationChannel(IncomingCallChannel.ID).sound)
    }

    @Test
    @Config(sdk = [26, 29])
    fun olderAndroidRetainsLegacySettingsWhenUserChoiceCannotBeDetermined() {
        manager.createNotificationChannel(legacy())
        assertEquals(IncomingCallChannel.LEGACY_ID, IncomingCallChannel.create(app))
        assertNull(manager.getNotificationChannel(IncomingCallChannel.ID))
    }
}
