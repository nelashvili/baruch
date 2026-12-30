plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.elashvili.baruch"
    compileSdk { version = release(37) { minorApiLevel = 2 } }
    ndkVersion = "30.0.16248370"
    defaultConfig {
        applicationId = findProperty("appId") as String? ?: "com.elashvili.baruch"  // Another one sits beside the published app.
        minSdk = 34  // Before Android 14, adb can't hear internet calls.
        targetSdk = 36
        // Given by release.sh.
        versionCode = (findProperty("appBuild") as String?)?.toInt() ?: 1
        versionName = findProperty("appVersion") as String? ?: "0.1"
        ndk { abiFilters += "arm64-v8a" }
        // Optimized in every build: without it, Whisper is far too slow to follow a call.
        externalNativeBuild { cmake { targets += "baruch-speech"; arguments += "-DCMAKE_BUILD_TYPE=Release" } }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    // Run speech/fetch.sh once before building.
    buildFeatures { compose = true }
    externalNativeBuild { cmake { path = file("../speech/CMakeLists.txt"); version = "4.1.2" } }
    // The helper runs from the app's own file, as adb's shell.
    sourceSets["main"].java.directories.add("../helper/src")
    // The Mac app's notes code, built for Android, with the Swift libraries it needs.
    sourceSets["main"].jniLibs.directories.add("../third_party/swift")
    packaging { resources.excludes += listOf("META-INF/versions/**", "META-INF/*.md", "org/bouncycastle/**/*.properties") }
}

dependencies {
    implementation("com.github.MuntashirAkon:libadb-android:3.1.1")
    implementation("org.conscrypt:conscrypt-android:2.10.0")
    implementation("org.bouncycastle:bcpkix-jdk15to18:1.81")
    // Claude, from Anthropic.
    implementation("com.anthropic:anthropic-java:3.27.0")
    implementation(platform("androidx.compose:compose-bom:2026.12.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.lifecycle:lifecycle-service:2.11.1")
    testImplementation("junit:junit:4.13.2")
    // The one in the SDK is only a stand-in.
    testImplementation("org.json:json:20250517")
}
