package dev.connect.connect_mobile

import android.app.Application
import android.content.pm.PackageInfo
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, manifest = Config.NONE, sdk = [26, 33])
class AppVersionTest {
    @Suppress("DEPRECATION")
    @Test
    fun readsTheInstalledPackagesVersionInsteadOfAnAppOrEngineConstant() {
        val app = RuntimeEnvironment.getApplication()
        val info = PackageInfo().apply {
            packageName = app.packageName
            versionName = "9.8.7"
            versionCode = 321
            applicationInfo = app.applicationInfo
        }
        shadowOf(app.packageManager).installPackage(info)
        assertEquals(mapOf("version" to "9.8.7", "build" to "321"), AppVersion(app).read())
    }
}
