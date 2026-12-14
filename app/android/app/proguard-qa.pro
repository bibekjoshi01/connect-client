# Android loads the runner from the instrumentation manifest. The QA runner
# and JUnit are shared by the target and test APK, including reflective entry points.
-keep class androidx.test.** { *; }
-keep class org.junit.** { *; }

# The separately compiled device tests can call Kotlin and app code that the
# target app does not reach on its own.
-keep class kotlin.** { *; }
-keep class dev.connect.connect_mobile.** { *; }
