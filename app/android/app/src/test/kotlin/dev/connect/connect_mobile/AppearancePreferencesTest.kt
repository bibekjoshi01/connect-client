package dev.connect.connect_mobile

import android.app.Application
import android.content.Context
import java.io.File
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, manifest = Config.NONE, sdk = [33])
class AppearancePreferencesTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()

    @Before fun clearTestPreferences() {
        context.getSharedPreferences("app_preferences", Context.MODE_PRIVATE).edit().clear().commit()
    }

    @Test fun selectionIsWrittenToDiskAndRestoredByANewInstance() {
        assertEquals("system", AppearancePreferences(context).readTheme())
        for (mode in listOf("dark", "system", "light")) {
            assertTrue(AppearancePreferences(context).writeTheme(mode))
            assertEquals(mode, AppearancePreferences(context).readTheme())
            val xml = File(context.applicationInfo.dataDir, "shared_prefs/app_preferences.xml").readText()
            assertTrue(xml.contains(">" + mode + "</string>"))
        }
    }

    @Test fun invalidInputCannotReplaceTheSavedChoice() {
        val preferences = AppearancePreferences(context)
        assertTrue(preferences.writeTheme("dark"))
        assertFalse(preferences.writeTheme(null))
        assertFalse(preferences.writeTheme("unexpected"))
        assertEquals("dark", AppearancePreferences(context).readTheme())
    }
}
