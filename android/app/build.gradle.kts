import java.security.KeyStore
import java.security.MessageDigest
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// android/key.properties (gitignored) names the release keystore. Without
// it a release build is signed
// with the debug key, so a clean checkout still builds.
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val releaseKeyFields = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val hasReleaseKey = releaseKeyFields.all { !keyProperties.getProperty(it).isNullOrBlank() }
if (!keyProperties.isEmpty && !hasReleaseKey) {
    throw GradleException("android/key.properties must set ${releaseKeyFields.joinToString()}")
}

// OpenDash's package belongs to OpenDash's key. A release under it signed by
// another key can't install over OpenDash, and its helper then blocks
// OpenDash from installing again (a copy shipped like that, 2026-12-22). So a
// release build of this package must be signed by the release key on record;
// a fork gives itself its own package first (AGENTS.md). A debug build, and
// OPENDASH_UNOFFICIAL_RELEASE=1 for one's own scooter, are not held to it:
// such a build calls itself unofficial on the scooter (official_build.dart).
val openDashPackage = "in.abhijithvijayan.opendash"
val openDashReleaseCert = "25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee"
fun releaseKeyCert(): String? {
    if (!hasReleaseKey) return null
    return try {
        val store = rootProject.file(keyProperties.getProperty("storeFile"))
        val ks = KeyStore.getInstance(store, keyProperties.getProperty("storePassword").toCharArray())
        val cert = ks.getCertificate(keyProperties.getProperty("keyAlias")) ?: return null
        MessageDigest.getInstance("SHA-256").digest(cert.encoded).joinToString("") { "%02x".format(it) }
    } catch (e: Exception) {
        null
    }
}

android {
    namespace = "in.abhijithvijayan.opendash"
    // Pinned so a Flutter upgrade can't move them. The
    // head unit is API 29; target 36 is what every build so far has run as,
    // and raising or lowering it changes background-start and overlay rules.
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "in.abhijithvijayan.opendash"
        minSdk = 24
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // For trying the "build that does not start" fallback
        // only (`OPENDASH_CRASH=kotlin scripts/deploy.sh`): the activity
        // throws before the Flutter engine exists. scripts/release.sh
        // refuses to build with it.
        buildConfigField("boolean", "CRASH_AT_START", (project.findProperty("opendash.crash") == "kotlin").toString())
    }

    buildFeatures {
        buildConfig = true
    }

    // What OpenDash and OpenDash Helper say to each other (HelperBridge.kt).
    sourceSets["main"].kotlin.srcDir("../helper-contract")
    // What OpenDash and the OpenDash Link engine say to each other
    // (LinkEngineBridge.kt), plus the pure link lifecycle state machine.
    sourceSets["main"].kotlin.srcDir("../link-contract")
    // What OpenDash and its projection apps, OpenDash Auto and OpenDash Play,
    // say to each other (ProjectionLinkService.kt).
    sourceSets["main"].kotlin.srcDir("../projection-contract")
    // The island's window and look, drawn by OpenDash or by the helper.
    sourceSets["main"].kotlin.srcDir("../island")

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                // Absolute, or relative to android/.
                storeFile = rootProject.file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// OpenDash Helper (android/helper) travels inside OpenDash: the companion
// installs it from here, and OpenDash offers it when the installed one is
// older (HelperBridge.kt). The helper is built like OpenDash (debug with
// debug, else release), so both are signed alike and can link.
val helperAssets: File = layout.buildDirectory.dir("generated/helperAssets").get().asFile
android.sourceSets["main"].assets.srcDir(helperAssets)
for (variant in listOf("Debug", "Profile", "Release")) {
    val helperVariant = if (variant == "Debug") "debug" else "release"
    val bundle = tasks.register<Copy>("bundleHelper$variant") {
        dependsOn(":helper:assemble${helperVariant.replaceFirstChar { it.uppercase() }}")
        from(project(":helper").layout.buildDirectory.dir("outputs/apk/$helperVariant")) {
            include("*.apk")
            rename { "helper.apk" }
        }
        into(File(helperAssets, "helper"))
    }
    // Every task of this variant that reads the assets waits for the copy
    // (merging them, and lint's view of them in a release build).
    tasks.configureEach {
        if (name != bundle.name && name.contains(variant) && (name.contains("Assets", ignoreCase = true) || name.contains("lint", ignoreCase = true))) dependsOn(bundle)
    }
}

dependencies {
    // GitHub is asked through OkHttp for its DNS hook: names the network
    // cannot resolve are asked of 1.1.1.1 over HTTPS (Net.kt).
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.squareup.okhttp3:okhttp-dnsoverhttps:4.12.0")
    // The update-callback layouts are checked on the JVM (OtaDecoderTest).
    testImplementation("junit:junit:4.13.2")
    // DirectTls is checked against a local TLS server with a test certificate.
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    testImplementation("com.squareup.okhttp3:okhttp-tls:4.12.0")
}

gradle.taskGraph.whenReady {
    val releasing = allTasks.any { it.project == project && Regex("^(assemble|bundle|package)\\w*Release$").matches(it.name) }
    if (!releasing || android.defaultConfig.applicationId != openDashPackage) return@whenReady
    if (System.getenv("OPENDASH_UNOFFICIAL_RELEASE") == "1") return@whenReady
    if (releaseKeyCert() == openDashReleaseCert) return@whenReady
    throw GradleException(
        """
        |A release build of $openDashPackage must be signed by OpenDash's release key.
        |
        |$openDashPackage is OpenDash's package. A release under it signed by any other key
        |cannot install over OpenDash, and the helper inside it then stops OpenDash from
        |installing again on that scooter.
        |
        |If this is a fork, give it its own package first: see AGENTS.md ("Forks").
        |For a release-mode build for your own scooter only, set OPENDASH_UNOFFICIAL_RELEASE=1;
        |that build shows itself as unofficial on the scooter.
        """.trimMargin()
    )
}
