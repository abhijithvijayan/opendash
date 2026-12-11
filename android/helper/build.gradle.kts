import java.util.Properties

plugins {
    id("com.android.application")
}

// Signed like OpenDash: the link between the two is a signature permission,
// so a debug OpenDash pairs with a debug helper and a release one with a
// release one (android/app/build.gradle.kts bundles the matching build).
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val hasReleaseKey = listOf("storeFile", "storePassword", "keyAlias", "keyPassword").all { !keyProperties.getProperty(it).isNullOrBlank() }

android {
    namespace = "in.abhijithvijayan.opendash.helper"
    compileSdk = 36

    defaultConfig {
        applicationId = "in.abhijithvijayan.opendash.helper"
        minSdk = 29
        targetSdk = 36
        // Raised with every change to the helper: OpenDash offers its bundled
        // helper when the installed one is older.
        versionCode = 20
        versionName = "1.19"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets["main"].kotlin.srcDir("../helper-contract")
    // The island's window and look: one implementation, drawn by OpenDash
    // without the helper and by the helper with it.
    sourceSets["main"].kotlin.srcDir("../island")
    // SystemClock answers 0 on the JVM; the tests pass their own times.
    testOptions.unitTests.isReturnDefaultValues = true

    // OpenDash's own fonts (Archivo is the island's), with their licences.
    sourceSets["main"].assets.srcDir(rootProject.file("../assets/fonts"))

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = rootProject.file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // It rides inside every OpenDash APK: keep it small.
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}
