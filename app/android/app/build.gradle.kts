import java.io.File
import java.util.Base64
import java.util.Properties
import org.gradle.api.DefaultTask
import org.gradle.api.GradleException
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.RegularFileProperty
import org.gradle.api.tasks.InputFile
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.TaskAction

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---- Release Signing ----
// Priority: CI env vars (FIRA_KEYSTORE_BASE64 or FIRA_KEYSTORE_PATH)
//           > app/android/key.properties (local, gitignored)
//           > debug signing fallback (with warning; blocked on tag releases in CI).
data class ReleaseSigning(
    val storeFile: File,
    val storePassword: String,
    val keyAlias: String,
    val keyPassword: String,
    val source: String,
)

fun loadReleaseSigning(): ReleaseSigning? {
    val envKeystoreB64 = System.getenv("FIRA_KEYSTORE_BASE64")?.trim().orEmpty()
    val envKeystorePath = System.getenv("FIRA_KEYSTORE_PATH")?.trim().orEmpty()
    if (envKeystoreB64.isNotEmpty() || envKeystorePath.isNotEmpty()) {
        val storePassword = System.getenv("FIRA_KEYSTORE_PASSWORD").orEmpty()
        val alias = System.getenv("FIRA_KEY_ALIAS")?.trim().orEmpty()
        val keyPassword = System.getenv("FIRA_KEY_PASSWORD")?.takeIf { it.isNotEmpty() } ?: storePassword
        if (storePassword.isEmpty() || alias.isEmpty()) {
            logger.warn(
                "w: FIRA_KEYSTORE_BASE64/FIRA_KEYSTORE_PATH is set but FIRA_KEYSTORE_PASSWORD / FIRA_KEY_ALIAS are missing; ignoring it.",
            )
        } else if (envKeystoreB64.isNotEmpty()) {
            val out = layout.buildDirectory.file("signing/release.jks").get().asFile
            out.parentFile.mkdirs()
            out.writeBytes(Base64.getMimeDecoder().decode(envKeystoreB64))
            return ReleaseSigning(
                out,
                storePassword,
                alias,
                keyPassword,
                "environment (FIRA_KEYSTORE_BASE64)",
            )
        } else {
            val file = File(envKeystorePath)
            if (file.isFile) {
                return ReleaseSigning(
                    file,
                    storePassword,
                    alias,
                    keyPassword,
                    "environment (FIRA_KEYSTORE_PATH)",
                )
            } else {
                logger.warn("w: FIRA_KEYSTORE_PATH does not exist: ${file.path}; ignoring it.")
            }
        }
    }

    val propsFile = rootProject.file("key.properties")
    if (propsFile.isFile) {
        val props = Properties().apply { propsFile.inputStream().use { load(it) } }
        val storeFilePath = props.getProperty("storeFile")?.trim().orEmpty()
        val storePassword = props.getProperty("storePassword").orEmpty()
        val alias = props.getProperty("keyAlias")?.trim().orEmpty()
        val keyPassword = props.getProperty("keyPassword")?.takeIf { it.isNotEmpty() } ?: storePassword
        val storeFile = if (storeFilePath.isEmpty()) null else rootProject.file(storeFilePath)
        when {
            storeFile == null || storePassword.isEmpty() || alias.isEmpty() ->
                logger.warn(
                    "w: key.properties is incomplete (need storeFile, storePassword, keyAlias, keyPassword); ignoring it.",
                )
            !storeFile.isFile ->
                logger.warn(
                    "w: key.properties points to a keystore that does not exist: ${storeFile.path}; ignoring it.",
                )
            else -> return ReleaseSigning(storeFile, storePassword, alias, keyPassword, "key.properties")
        }
    }
    return null
}

val releaseSigning = loadReleaseSigning()

android {
    namespace = "dev.fira.fira_player"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    dependenciesInfo {
        // Omit Google's encrypted DependencyInfoBlock for FOSS reproducible builds.
        includeInApk = false
        includeInBundle = false
    }

    signingConfigs {
        releaseSigning?.let { rs ->
            create("release") {
                storeFile = rs.storeFile
                storePassword = rs.storePassword
                keyAlias = rs.keyAlias
                keyPassword = rs.keyPassword
                // Keep v1 JAR signing alongside v2/v3 for broad OEM installer compatibility.
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    defaultConfig {
        applicationId = "dev.fira.fira_player"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    packaging {
        jniLibs {
            // Extract libmpv.so and native libraries into applicationInfo.nativeLibraryDir
            // so runtime diagnostics can inspect libmpv.so on disk and future Android BD-J
            // builds can leverage apk_data_file SELinux native-lib staging if needed.
            useLegacyPackaging = true
            // Preserve pre-verified libmpv.so bytes untouched so AGP's NDK 28.2 stripper
            // does not alter NDK 30 libmpv.so and break libmpv_sha256 verification against
            // assets/fira-dovi-capability-manifest.json.
            keepDebugSymbols.add("**/libmpv.so")
        }
    }

    buildTypes {
        release {
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            if (releaseSigning != null) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                // Local `flutter run --release` fallback; CI tag builds refuse debug-signed APKs.
                signingConfig = signingConfigs.getByName("debug")
            }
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

abstract class CopyFiraDoviManifestTask : DefaultTask() {
    @get:InputFile
    @get:PathSensitive(PathSensitivity.NONE)
    abstract val manifestFile: RegularFileProperty

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    @TaskAction
    fun copyManifest() {
        val out = outputDir.get().asFile
        out.deleteRecursively()
        out.mkdirs()
        manifestFile.get().asFile.copyTo(
            out.resolve("fira-dovi-capability-manifest.json"),
            overwrite = true,
        )
    }
}

val firaDoviManifestPath = providers.gradleProperty("firaDoviManifest").orNull
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?: providers.environmentVariable("FIRA_DOVI_MANIFEST_PATH").orNull?.trim().orEmpty()

if (firaDoviManifestPath.isNotEmpty()) {
    val rawFile = File(firaDoviManifestPath)
    val candidates = if (rawFile.isAbsolute) {
        listOf(rawFile)
    } else {
        listOf(file(firaDoviManifestPath), rootProject.file(firaDoviManifestPath))
    }
    val manifestSource = candidates.firstOrNull { it.isFile }
        ?: throw GradleException(
            "FIRA_DOVI_MANIFEST_PATH / -PfiraDoviManifest was set to '$firaDoviManifestPath', " +
                "but no file exists at: ${candidates.joinToString(" or ") { it.path }}",
        )
    androidComponents {
        onVariants { variant ->
            val capName = variant.name.replaceFirstChar { it.uppercase() }
            val copyTask = tasks.register<CopyFiraDoviManifestTask>("copyFiraDoviManifest$capName") {
                manifestFile.set(manifestSource)
                outputDir.set(layout.buildDirectory.dir("generated/firaDoviAssets/${variant.name}"))
            }
            variant.sources.assets?.addGeneratedSourceDirectory(
                copyTask,
                CopyFiraDoviManifestTask::outputDir,
            )
        }
    }
    logger.lifecycle("Fira Player: bundling DoVi capability manifest from ${manifestSource.path}.")
}

dependencies {
    val media3Version = "1.6.1"
    implementation("androidx.media3:media3-common:$media3Version")
    implementation("androidx.media3:media3-datasource-okhttp:$media3Version")
    implementation("androidx.media3:media3-exoplayer:$media3Version")
    implementation("androidx.media3:media3-exoplayer-hls:$media3Version")
    implementation("androidx.media3:media3-exoplayer-dash:$media3Version")
    implementation("androidx.media3:media3-session:$media3Version")
    implementation("androidx.media3:media3-ui:$media3Version")
    testImplementation("junit:junit:4.13.2")
}

val signingSource = releaseSigning?.source
if (signingSource != null) {
    logger.lifecycle("Fira Player: release builds are signed with the release key from $signingSource.")
} else {
    gradle.taskGraph.whenReady {
        if (allTasks.any { it.project == project && it.name.contains("Release") }) {
            logger.warn(
                "w: Fira Player: no release keystore found (app/android/key.properties or FIRA_KEYSTORE_BASE64). " +
                    "Release build is signed with the DEBUG key; do not publish it.",
            )
        }
    }
}
