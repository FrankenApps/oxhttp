import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.io.FileNotFoundException

group = "com.flutter_rust_bridge.rhttp"
version = "1.0-SNAPSHOT"

buildscript {
    val kotlinVersion = "2.2.20"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:8.11.2")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
        classpath("org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

// AGP 9 compiles Kotlin itself ("built-in Kotlin"), and applying the Kotlin
// Android plugin on top of it fails. Apps can opt out with
// `android.builtInKotlin=false`, in which case the plugin is required again,
// just like on AGP 8.
val agpMajorVersion = com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION
    .substringBefore('.')
    .toInt()
val builtInKotlin = agpMajorVersion >= 9 &&
    providers.gradleProperty("android.builtInKotlin").orNull?.toBoolean() != false

if (!builtInKotlin) {
    apply(plugin = "org.jetbrains.kotlin.android")
}

android {
    namespace = "com.flutter_rust_bridge.rhttp"

    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    defaultConfig {
        minSdk = 24
    }
}

// The Kotlin Android extension only exists if the Kotlin Android plugin is
// applied. With built-in Kotlin, the JVM target follows compileOptions above.
pluginManager.withPlugin("org.jetbrains.kotlin.android") {
    extensions.configure<org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension> {
        compilerOptions {
            jvmTarget = JvmTarget.JVM_17
        }
    }
}

fun findCargo(): String {
    val isWindows = System.getProperty("os.name").lowercase().contains("win")
    val exe = if (isWindows) "cargo.exe" else "cargo"

    val home = System.getProperty("user.home")

    val candidates = mutableListOf<String>()

    // Check if cargo is resolvable from the PATH (normally this should work, but there are edge
    // cases, in which the fallbacks below may need to be used).
    if (isCargo("cargo")) {
        return "cargo"
    }

    // 1. CARGO_HOME
    val cargoHome = System.getenv("CARGO_HOME")
    if (cargoHome != null) {
        candidates += "$cargoHome/bin/$exe"
    }

    // 2. Default cargo home
    candidates += "$home/.cargo/bin/$exe"

    // 3. Common installation locations
    candidates += listOf(
        "/opt/homebrew/bin/cargo",   // macOS (Apple Silicon)
        "/usr/local/bin/cargo",      // macOS (Intel) / Linux
        "/usr/bin/cargo",            // Linux
    )

    // 4. Check candidates
    candidates.firstOrNull { File(it).exists() }?.let {
        if (File(it).canExecute() && isCargo(it)) {
            return it
        }
    }

    throw FileNotFoundException("Unable to find cargo executable")
}

/**
 * Locates the `rust/` crate directory of the `rhttp_dart` package.
 *
 * In a pub workspace (this repo) `rhttp_dart` is a sibling of `rhttp`, so a
 * relative path resolves it. When both packages are published, the consuming
 * app pulls them into separate, version-hashed pub-cache directories, so the
 * relative path no longer works. In that case we resolve `rhttp_dart` from the
 * app's `.dart_tool/package_config.json` (which Flutter generates before the
 * Android build), the same source the Dart tooling itself uses.
 */
fun resolveRhttpDartRustDir(): File {
    // Fast path: workspace / monorepo layout (sibling of this package).
    val sibling = project.file("../../rhttp_dart/rust")
    if (File(sibling, "Cargo.toml").exists()) {
        return sibling
    }

    // Published layout: resolve via the consuming app's package_config.json.
    val packageConfig = findPackageConfig()
        ?: throw FileNotFoundException(
            "Could not find .dart_tool/package_config.json to locate the rhttp_dart package"
        )

    val pkg = Json.decodeFromString<JsonObject>(packageConfig.readText())
        .getValue("packages")
        .jsonArray
        .firstOrNull { it.jsonObject.getValue("name").jsonPrimitive.content == "rhttp_dart" }
        ?.jsonObject
        ?: throw FileNotFoundException("rhttp_dart not listed in ${packageConfig.path}")

    // `rootUri` is either an absolute file:// URI (hosted deps) or a path
    // relative to the .dart_tool directory (path/workspace deps); URI.resolve
    // handles both correctly.
    val rootUri = pkg.getValue("rootUri").jsonPrimitive.content
    val root = File(packageConfig.parentFile.toURI().resolve(rootUri))
    return File(root, "rust")
}

/** Walks up from the app's Android project to find its package_config.json. */
fun findPackageConfig(): File? {
    var dir: File? = rootProject.projectDir
    while (dir != null) {
        val candidate = File(dir, ".dart_tool/package_config.json")
        if (candidate.exists()) return candidate
        dir = dir.parentFile
    }
    return null
}

fun findRustlsPlatformVerifierAar(): File {
    val dependencyJson = providers.exec {
        workingDir = resolveRhttpDartRustDir()
        commandLine(findCargo(), "metadata", "--format-version", "1")
    }.standardOutput.asText

    val pkg = Json.decodeFromString<JsonObject>(dependencyJson.get())
        .getValue("packages")
        .jsonArray
        .first { element ->
            element.jsonObject.getValue("name").jsonPrimitive.content == "rustls-platform-verifier-android"
        }.jsonObject

    val manifestPath = pkg.getValue("manifest_path").jsonPrimitive.content
    val version = pkg.getValue("version").jsonPrimitive.content
    val crateRoot = File(manifestPath).parentFile
    return File(crateRoot, "maven/rustls/rustls-platform-verifier/$version/rustls-platform-verifier-$version.aar")
}

fun extractRustlsPlatformVerifierClasses(): File {
    val aar = findRustlsPlatformVerifierAar()
    val outDir = File(layout.buildDirectory.get().asFile, "rustls-platform-verifier")
    val out = File(outDir, "classes.jar")
    if (!out.exists() || aar.lastModified() > out.lastModified()) {
        outDir.mkdirs()
        copy {
            from(zipTree(aar)) { include("classes.jar") }
            into(outDir)
        }
    }
    return out
}

fun isCargo(executable: String): Boolean {
    return try {
        val result = providers.exec {
            commandLine(executable, "--version")
            isIgnoreExitValue = true
        }

        val exitOk = result.result.get().exitValue == 0
        val output = result.standardOutput.asText.get()

        exitOk && output.contains("cargo")
    } catch (e: Exception) {
        false
    }
}

dependencies {
    implementation(files(extractRustlsPlatformVerifierClasses()))
}