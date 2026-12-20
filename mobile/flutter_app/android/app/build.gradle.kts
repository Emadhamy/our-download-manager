import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---------------------------------------------------------------------------
// Release signing.
//
// The keystore secrets are never committed: create
// `mobile/flutter_app/android/key.properties` (ignored by git) next to this
// module, based on `key.properties.example`:
//
//     storePassword=...
//     keyPassword=...
//     keyAlias=...
//     storeFile=/absolute/path/to/my-release-key.jks
//
// While the file is absent the release build keeps using the debug key, so
// the pipeline still works before the keystore is set up. Once it is present
// and complete, release APKs are signed with that key instead.
// ---------------------------------------------------------------------------
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasKeystoreFile = keystorePropertiesFile.exists()
if (hasKeystoreFile) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// Absolute paths are used as-is; a relative path is first resolved against
// `android/` and then against the module directory, so both layouts work.
fun releaseStoreFile(raw: String): File {
    val candidate = File(raw)
    if (candidate.isAbsolute) return candidate
    val fromRoot = rootProject.file(raw)
    return if (fromRoot.exists()) fromRoot else candidate
}

val releaseSigningConfigured = hasKeystoreFile && listOf(
    "storeFile",
    "storePassword",
    "keyPassword",
    "keyAlias",
).all { !keystoreProperties.getProperty(it).isNullOrBlank() }

if (hasKeystoreFile && !releaseSigningConfigured) {
    throw GradleException(
        "key.properties exists but is incomplete. Set storeFile, " +
            "storePassword, keyPassword and keyAlias (see " +
            "key.properties.example), or delete key.properties to keep " +
            "debug signing.",
    )
}

if (releaseSigningConfigured) {
    logger.lifecycle("ODM: release builds will be signed with the configured keystore.")
} else {
    logger.lifecycle("ODM: no key.properties found — release builds use the debug key.")
}

android {
    namespace = "com.odm.odm_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Keep this applicationId stable: existing installs only receive
        // updates when the package name and signing key stay the same.
        applicationId = "com.odm.odm_app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // versionCode / versionName come from pubspec.yaml (currently
        // 0.0.1+12). With split APKs Flutter adds 1000 * ABI_VERSION.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Only arm64 is shipped (the Rust bridge + yt-dlp/ffmpeg natives).
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    packaging {
        jniLibs {
            // youtubedl-android runs bundled executables (python, ffmpeg,
            // yt-dlp) straight out of nativeLibraryDir, so they must be
            // extracted from the APK instead of loaded from the archive.
            useLegacyPackaging = true
            // Our app-level jniLibs override four files shipped by the
            // youtubedl-android AARs (a minimal FFmpeg 7.1.1 build and a
            // trimmed Python runtime — see scripts/android-media/README.md).
            // AGP prefers the app module copy; list them here so packaging
            // never fails on the duplicate path.
            pickFirsts += listOf(
                "lib/arm64-v8a/libffmpeg.so",
                "lib/arm64-v8a/libffprobe.so",
                "lib/arm64-v8a/libffmpeg.zip.so",
                "lib/arm64-v8a/libpython.zip.so",
            )
        }
    }

    signingConfigs {
        if (releaseSigningConfigured) {
            create("release") {
                storeFile = releaseStoreFile(
                    keystoreProperties.getProperty("storeFile").trim(),
                )
                storePassword = keystoreProperties.getProperty("storePassword").trim()
                keyAlias = keystoreProperties.getProperty("keyAlias").trim()
                keyPassword = keystoreProperties.getProperty("keyPassword").trim()
            }
        }
    }

    buildTypes {
        release {
            // Signed with the private release key when android/key.properties
            // exists; otherwise debug signing keeps `flutter build apk` working.
            signingConfig = if (releaseSigningConfigured) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Keep the dex unshrunk: youtubedl-android loads Apache Commons
            // Compress / Jackson classes reflectively, and R8's shrinking left
            // ExtraFieldUtils out → NoClassDefFoundError ("rd") during engine
            // init (phase 10.3 fix). The APK is dominated by native libs, so
            // the extra dex costs only a couple of MB.
            isMinifyEnabled = false
            isShrinkResources = false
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

dependencies {
    // Video downloads: yt-dlp (pure-Python zipapp + bundled Android Python)
    // and ffmpeg (muxing, audio extraction, subtitle embedding).
    implementation("io.github.junkfood02.youtubedl-android:library:0.18.1")
    implementation("io.github.junkfood02.youtubedl-android:ffmpeg:0.18.1")
}
