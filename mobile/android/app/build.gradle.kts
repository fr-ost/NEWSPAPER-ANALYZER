import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The app's own signing key: android/key.properties on a computer, or the same
// four values as environment variables on GitHub Actions. Neither is ever
// committed. A phone takes an update only from the key the app came with, so a
// build without the key must not pass for the real app: it is signed with the
// debug key and installs under a name of its own, beside it.
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

fun signing(name: String, env: String): String? = keyProperties.getProperty(name) ?: System.getenv(env)?.takeIf { it.isNotBlank() }

// The processor types asked for with --target-platform. Plugins bring theirs
// for all types, and a phone whose type has some libraries in the APK but not
// Flutter's own would install the app and crash.
val abis = (findProperty("target-platform") as String?).orEmpty().split(",")
    .mapNotNull { mapOf("android-arm" to "armeabi-v7a", "android-arm64" to "arm64-v8a", "android-x64" to "x86_64")[it] }

val keystore = signing("storeFile", "BCS_KEYSTORE_FILE")?.let { file(it) }?.takeIf { it.exists() }

android {
    namespace = "net.shahriarahmed.bcsdailynews"
    // flutter_local_notifications compiles against 37.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "net.shahriarahmed.bcsdailynews"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Flutter's plugin has put all types in already.
        if (abis.isNotEmpty() && !hasProperty("split-per-abi")) ndk {
            abiFilters.clear()
            abiFilters += abis
        }
    }

    androidResources {
        // The libraries' own texts: in the reader's language or English.
        localeFilters += listOf("en", "bn")
    }

    packaging {
        // An APK handed out directly (-P compact-libs=true) carries its native
        // code compressed, about half the download. On Google Play the
        // store's own compression does that, and phones run the code in place.
        jniLibs.useLegacyPackaging = hasProperty("compact-libs")
    }

    signingConfigs {
        if (keystore != null) {
            create("app") {
                storeFile = keystore
                storePassword = signing("storePassword", "BCS_KEYSTORE_PASSWORD")
                keyAlias = signing("keyAlias", "BCS_KEY_ALIAS")
                keyPassword = signing("keyPassword", "BCS_KEY_PASSWORD")
                // So that the key can be changed one day without a new app.
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            if (keystore != null) {
                signingConfig = signingConfigs.getByName("app")
            } else {
                signingConfig = signingConfigs.getByName("debug")
                applicationIdSuffix = ".trial"
                versionNameSuffix = "-trial"
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("androidx.core:core:1.19.0")
}

flutter {
    source = "../.."
}
