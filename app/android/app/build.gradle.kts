import java.util.Properties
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
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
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

// Platform calling and push transport only; our native media engine is unchanged.
dependencies {
    testImplementation("junit:junit:4.13.2")
    implementation("androidx.core:core-telecom:1.0.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("com.google.firebase:firebase-messaging:26.0.2")
}
