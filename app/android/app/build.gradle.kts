import java.util.Properties
import java.util.Base64
import java.net.URI
import groovy.json.JsonSlurper

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.connect.connect_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        resValues = true
    }
    testOptions {
        unitTests.isIncludeAndroidResources = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Provisional development identifier; approve the release identifier later.
        applicationId = "dev.connect.connect_mobile"
        manifestPlaceholders["appLabel"] = "Connect"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // The native cold-push receiver must use the same public origin as Dart.
        val defines = (project.findProperty("dart-defines") as? String).orEmpty()
            .split(',').mapNotNull {
                runCatching { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }.getOrNull()
            }
        val apiOrigin = defines.firstOrNull { it.startsWith("API_BASE_URL=") }
            ?.substringAfter('=') ?: "https://connect.bibekjoshi01.com.np"
        val parsed = URI(apiOrigin)
        val local = parsed.host in listOf("localhost", "127.0.0.1", "::1", "[::1]", "10.0.2.2")
        val production = gradle.startParameter.taskNames.any { it.contains("release", true) || it.contains("profile", true) }
        require(parsed.scheme == "https" || (!production && local && parsed.scheme == "http")) { "Native call receipts require an HTTPS API origin" }
        require(!parsed.host.isNullOrEmpty() && parsed.userInfo == null && parsed.query == null && parsed.fragment == null && parsed.path in listOf("", "/")) { "API_BASE_URL must be an origin" }
        resValue("string", "connect_api_origin", apiOrigin.trimEnd('/'))
    }

    val signingFile = rootProject.file("key.properties")
    if (signingFile.exists()) {
        val keys = Properties().apply { signingFile.inputStream().use { load(it) } }
        signingConfigs.create("production") {
            storeFile = file(requireNotNull(keys.getProperty("storeFile")))
            storePassword = keys.getProperty("storePassword")
            keyAlias = keys.getProperty("keyAlias")
            keyPassword = keys.getProperty("keyPassword")
        }
        buildTypes.getByName("release").signingConfig = signingConfigs.getByName("production")
    }
    val firebaseFile = file("google-services.json")
    if (firebaseFile.exists() && providers.gradleProperty("connectQa").orNull != "true") {
        val config = JsonSlurper().parse(firebaseFile) as Map<*, *>
        val project = config["project_info"] as Map<*, *>
        val client = (config["client"] as List<*>).map { it as Map<*, *> }.firstOrNull {
            val info = it["client_info"] as Map<*, *>
            (info["android_client_info"] as Map<*, *>)["package_name"] == defaultConfig.applicationId
        } ?: error("Firebase configuration does not match the Android application ID")
        val info = client["client_info"] as Map<*, *>
        val apiKey = (client["api_key"] as List<*>).first() as Map<*, *>
        defaultConfig.resValue("string", "google_app_id", info["mobilesdk_app_id"] as String)
        defaultConfig.resValue("string", "gcm_defaultSenderId", project["project_number"] as String)
        defaultConfig.resValue("string", "project_id", project["project_id"] as String)
        defaultConfig.resValue("string", "google_api_key", apiKey["current_key"] as String)
    }
    if (gradle.startParameter.taskNames.any { it.contains("release", true) }) {
        require(providers.gradleProperty("connectQa").orNull != "true") { "QA configuration cannot produce a release build" }
        require(signingFile.exists()) { "Release requires private app/android/key.properties signing configuration" }
        require(firebaseFile.exists()) { "Release requires app/android/app/google-services.json for incoming calls" }
    }

    // Opt-in isolated device QA install. The normal app and its session stay intact.
    buildTypes {
        getByName("debug") {
            if (providers.gradleProperty("connectQa").orNull == "true") {
                applicationIdSuffix = ".qa"
                manifestPlaceholders["appLabel"] = "Connect QA"
                if (providers.gradleProperty("connectQaMinify").orNull == "true") {
                    isMinifyEnabled = true
                    proguardFiles(
                        getDefaultProguardFile("proguard-android-optimize.txt"),
                        "proguard-rules.pro",
                        "proguard-qa.pro",
                    )
                }
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("CMakeLists.txt")
            version = "3.22.1"
        }
    }

    // Release signing and Firebase configuration are supplied privately at deployment.
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Resource-backed host tests package the assets generated by Flutter.
tasks.matching { it.name == "packageDebugUnitTestForUnitTest" }.configureEach {
    dependsOn("copyFlutterAssetsDebug")
}

dependencies {
    // Flutter integration_test pins an older runner in the target debug app.
    // Keep target/test classpaths consistent; these never enter release builds.
    debugImplementation("androidx.test:runner:1.7.0")
    debugImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.18.1")
    implementation("androidx.core:core-telecom:1.0.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("com.google.firebase:firebase-messaging:26.0.2")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.32.0")
    // Maintained 4.x security release; 5.5.x requires compile SDK 37.
    implementation("com.squareup.okhttp3:okhttp:4.12.1")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.1")
}
