import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Release signing key, kept outside the repo. On Tower: /mnt/user/Internal/phone-copy,
// mounted at /key by build.sh. Android only installs an update signed with the same
// key, so the key and the app id must never change.
val keyProps = Properties().apply {
    val f = file(System.getenv("SIGNING_PROPS") ?: "/key/tilecam-signing.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "works.rainn.tilecam"
    compileSdk = 37

    defaultConfig {
        applicationId = "works.rainn.tilecam"
        minSdk = 29
        targetSdk = 36
        // build.sh passes the commit count, so every build installs as an update.
        versionCode = (System.getenv("VERSION_CODE") ?: "1").toInt()
        versionName = "1.0"
        // Phones (arm64) and the emulator (x86_64): keeps WebRTC's native code to two copies.
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    signingConfigs {
        create("release") {
            storeFile = keyProps.getProperty("storeFile")?.let { file(it) }
            storePassword = keyProps.getProperty("storePassword")
            keyAlias = keyProps.getProperty("keyAlias")
            keyPassword = keyProps.getProperty("keyPassword")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = if (keyProps.getProperty("storeFile") != null) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures { compose = true }

    testOptions { unitTests.isReturnDefaultValues = true }
}

dependencies {
    val bom = platform("androidx.compose:compose-bom:2026.09.00")
    implementation(bom)
    // Expressive components (MaterialExpressiveTheme, LoadingIndicator, button shapes).
    implementation("androidx.compose.material3:material3:1.5.0-rc01")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.11.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")

    // Google's WebRTC for Android, the same engine the Apple app uses (stasel/WebRTC).
    implementation("io.github.webrtc-sdk:android:150.7871.10")

    // Backdrop blur for the glass controls that sit over the video.
    implementation("dev.chrisbanes.haze:haze-android:2.2.0")
    implementation("dev.chrisbanes.haze:haze-blur-android:2.2.0")

    testImplementation("junit:junit:4.13.2")
    // Android's org.json is a stub on the JVM.
    testImplementation("org.json:json:20250517")
}
