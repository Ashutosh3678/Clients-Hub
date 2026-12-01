import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.lumen.lumen_studio"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.lumen.lumen_studio"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(FileInputStream(keystorePropertiesFile))
    }

    val releaseKeystorePath = System.getenv("ANDROID_KEYSTORE_PATH") ?: keystoreProperties.getProperty("storeFile")
    val releaseKeystorePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD") ?: keystoreProperties.getProperty("storePassword")
    val releaseKeyAlias = System.getenv("ANDROID_KEY_ALIAS") ?: keystoreProperties.getProperty("keyAlias")
    val releaseKeyPassword = System.getenv("ANDROID_KEY_PASSWORD") ?: keystoreProperties.getProperty("keyPassword")

    signingConfigs {
        getByName("debug") {
            enableV1Signing = true
            enableV2Signing = true
        }
        if (!releaseKeystorePath.isNullOrBlank() &&
            !releaseKeystorePassword.isNullOrBlank() &&
            !releaseKeyAlias.isNullOrBlank() &&
            !releaseKeyPassword.isNullOrBlank()) {
            create("release") {
                storeFile = file(releaseKeystorePath)
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
                enableV1Signing = true
                enableV2Signing = true
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

// ── Guard: never ship an APK without the E2EE crypto engine ──────────────────
// flutter_vodozemac compiles its native library with Rust (via cargokit).
// On Windows, cargokit's build script swallows failures such as
// "rustup not found in PATH", so Gradle reported BUILD SUCCESSFUL while the
// APK silently lacked libvodozemac_bindings_dart.so. Chat then cannot
// encrypt, no keys are published and messages are never sent.
// This check fails the build instead, with the fix in the message.
val cryptoLibName = "libvodozemac_bindings_dart.so"
tasks.configureEach {
    val variantMatch = Regex("^merge(\\w+)NativeLibs$").find(name) ?: return@configureEach
    val variant = variantMatch.groupValues[1]
    doLast {
        val found = outputs.files.asFileTree.matching { include("**/$cryptoLibName") }.files
        if (found.isEmpty()) {
            throw GradleException(
                """
                |$cryptoLibName is missing from the $variant build, so encrypted chat would not work.
                |flutter_vodozemac needs the Rust toolchain to compile it:
                |  1. Install Rust:  winget install Rustlang.Rustup   (or https://rustup.rs)
                |  2. Open a NEW terminal, then run:  flutter clean  and build again.
                |(The Rust error is printed above as 'Cargokit BuildTool failed'.)
                """.trimMargin()
            )
        }
    }
}
