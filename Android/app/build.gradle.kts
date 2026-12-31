import com.android.build.api.artifact.SingleArtifact
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.ZipFile

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// The way back from the Blood core to Swift, for a release or to compare: ./gradlew -PcallsInSwift, after shared/build.sh.
val callsInSwift = hasProperty("callsInSwift")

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
        externalNativeBuild { cmake {
            targets += if (callsInSwift) listOf("baruch-speech") else listOf("baruch-speech", "baruch-phone")
            // The second gives each a folder of its own, or an older core left there would get in the way of the other's.
            arguments += listOf("-DCMAKE_BUILD_TYPE=Release", "-DCALLS_IN_SWIFT=$callsInSwift")
        } }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    // Run speech/fetch.sh once before building.
    buildFeatures { compose = true }
    externalNativeBuild { cmake { path = file("../speech/CMakeLists.txt"); version = "4.1.2" } }
    // The helper runs from the app's own file, as adb's shell.
    sourceSets["main"].java.directories.add("../helper/src")
    // The code for calls (CallCore.kt), and for the way back the Swift libraries it needs.
    sourceSets["main"].kotlin.directories.add(if (callsInSwift) "src/swift/kotlin" else "src/blood/kotlin")
    if (callsInSwift) sourceSets["main"].jniLibs.directories.add("../third_party/swift")
    // They run the Blood core too, and need nothing of Swift's.
    if (!callsInSwift) sourceSets["test"].kotlin.directories.add("src/testBlood/kotlin")
    packaging { resources.excludes += listOf("META-INF/versions/**", "META-INF/*.md", "org/bouncycastle/**/*.properties") }
}

dependencies {
    implementation("com.github.MuntashirAkon:libadb-android:3.1.1")
    implementation("org.conscrypt:conscrypt-android:2.10.0")
    implementation("org.bouncycastle:bcpkix-jdk15to18:1.81")
    // Claude, from Anthropic.
    implementation("com.anthropic:anthropic-java:3.27.0")
    // The notes of private calls, from Google: runs a model on the phone.
    implementation("com.google.ai.edge.litertlm:litertlm-android:0.21.0")
    implementation(platform("androidx.compose:compose-bom:2026.12.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.lifecycle:lifecycle-service:2.11.1")
    testImplementation("junit:junit:4.13.2")
    // The one in the SDK is only a stand-in.
    testImplementation("org.json:json:20250517")
}

// The Blood core for the phone, and for the unit tests one for this Mac.
val core = rootDir.resolve("../core")
fun Exec.reads() {
    inputs.files(fileTree(core.resolve("blood")), fileTree(core.resolve("traps")), core.resolve("build.sh"), rootDir.resolve("core/host.sh"), rootDir.resolve("core/phone.c")).withPathSensitivity(PathSensitivity.RELATIVE)
}
val buildCore = tasks.register<Exec>("buildCore") {
    reads()
    outputs.dir(core.resolve("build/android"))
    commandLine(core.resolve("build.sh").path, "android")
}
/** -PshippedCore: without the traps that some of the tests need, and without those tests. */
val hasTraps = !hasProperty("shippedCore")
val buildCoreForTests = tasks.register<Exec>("buildCoreForTests") {
    reads()
    inputs.property("hasTraps", hasTraps)
    outputs.dir(core.resolve("build/phone-test"))
    environment("JAVA_HOME", System.getProperty("java.home"))
    commandLine(listOf(rootDir.resolve("core/host.sh").path) + if (hasTraps) emptyList() else listOf("plain"))
}
if (!callsInSwift) {
    tasks.configureEach { if (name.startsWith("configureCMake") || name.startsWith("buildCMake")) dependsOn(buildCore) }
    tasks.withType<Test>().configureEach {
        dependsOn(buildCoreForTests)
        inputs.files(fileTree(core.resolve("fixtures")), fileTree(core.resolve("build/phone-test"))).withPathSensitivity(PathSensitivity.RELATIVE)
        systemProperty("java.library.path", core.resolve("build/phone-test").path)
        systemProperty("fixtures", core.resolve("fixtures").path)
        systemProperty("hasTraps", hasTraps)
        findProperty("phoneCalls")?.let { systemProperty("phoneCalls", it) }  // More calls, made with shared/record/record.sh.
        findProperty("trapCalls")?.let { systemProperty("trapCalls", it) }  // Which ones PhoneRandomTrapTest makes up, such as 1-100.
        maxHeapSize = "2g"
    }
}

/** No app goes out with Swift in it by mistake, and every library can be loaded where memory comes in pages of 16 KB. */
abstract class CheckLibraries : DefaultTask() {
    @get:InputDirectory abstract val folder: DirectoryProperty
    @get:Input abstract val hasSwift: Property<Boolean>

    @TaskAction fun check() = folder.get().asFile.walk().filter { it.extension == "apk" }.forEach { apk ->
        ZipFile(apk).use { zip ->
            val libraries = zip.entries().asSequence().filter { it.name.endsWith(".so") }.toList()
            check(libraries.any { it.name.endsWith(if (hasSwift.get()) "/libBaruchBridge.so" else "/libbaruch-phone.so") }) { "$apk has no code for calls" }
            for (library in libraries) {
                val bytes = zip.getInputStream(library).use { it.readBytes() }
                // Its own name, or that of one it needs.
                if (!hasSwift.get()) check(!Regex("swift|BaruchBridge|Foundation|libdispatch|BlocksRuntime").containsMatchIn(library.name) && "libswiftCore.so" !in String(bytes, Charsets.ISO_8859_1)) { "$apk has a Swift library: ${library.name}" }
                val elf = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                val headers = elf.getLong(32).toInt(); val size = elf.getShort(54).toInt()
                for (i in 0 until elf.getShort(56).toInt()) {
                    val at = headers + i * size
                    check(elf.getInt(at) != 1 || elf.getLong(at + 48) >= 16384) { "${library.name} isn't made for pages of 16 KB" }
                }
            }
        }
    }
}
androidComponents.onVariants { variant ->
    val name = variant.name.replaceFirstChar(Char::uppercase)
    val check = tasks.register<CheckLibraries>("check${name}Libraries") { folder = variant.artifacts.get(SingleArtifact.APK); hasSwift = callsInSwift }
    tasks.matching { it.name == "assemble$name" }.configureEach { dependsOn(check) }
}
