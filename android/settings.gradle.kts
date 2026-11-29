pluginManagement {
    // Flutter invokes the checked-in Wrapper, which installs this rule before
    // the SDK's included build. Refuse an unprotected direct Gradle invocation.
    check(extensions.extraProperties.properties["bottleflipKotlinSecurityInit"] == "2.4.21") {
        "BottleFlip Android requires the checked-in Gradle Wrapper or tool/android_kotlin.init.gradle " +
            "as a Gradle initialization script before loading the Flutter SDK build."
    }

    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.21" apply false
}

// Use an isolated Gradle user home for release dependency validation.
buildCache {
    local {
        isEnabled = false
    }
}

include(":app")
