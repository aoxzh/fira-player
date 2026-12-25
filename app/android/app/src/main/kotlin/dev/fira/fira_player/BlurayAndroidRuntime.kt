// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

package dev.fira.fira_player

import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.system.Os
import java.io.File

/**
 * Android process-environment & storage foundation for Full Blu-ray Disc Menus
 * (HDMV & BD-J) inside libmpv + libbluray.
 *
 * Key Android runtime invariants (learned from Kodi Android BD-J & PojavLauncher):
 * - External storage (/sdcard/Android/data/...) is mounted `noexec` and cannot
 *   `dlopen()` `libjvm.so`; all BD-J runtime files must live inside internal
 *   app storage (`context.filesDir`, matching Flutter's `getApplicationSupportDirectory()`).
 * - HotSpot JIT relies on catching `SIGSEGV` for implicit null checks, which
 *   conflicts with Android ART's `libsigchain` and aborts the process with
 *   signal 11; `-Xint` (interpreter mode) MUST be set in `_JAVA_OPTIONS`.
 * - CWD and `/tmp` are not writable on Android; `-Djava.io.tmpdir` and
 *   `-XX:ErrorFile` must point at a writable app-private directory so HotSpot
 *   runs cleanly and emits diagnosable `hs_err_pid*.log` reports on fatal error.
 * - Android 14+ Safer Dynamic Code Loading (DCL) requires dynamically loaded
 *   `.so` (`0555`) and `.jar` (`0444`) files to be read-only.
 */
object BlurayAndroidRuntime {
    private const val MODE_SO_RX = 0x16D   // 0555 octal (r-xr-xr-x)
    private const val MODE_JAR_RO = 0x124  // 0444 octal (r--r--r--)
    private const val MODE_DIR_RWX = 0x1ED // 0755 octal (rwxr-xr-x)

    private val JVM_RELATIVE_PATHS = listOf(
        "lib/server/libjvm.so",
        "lib/client/libjvm.so",
        "lib/aarch64/server/libjvm.so",
        "lib/aarch64/client/libjvm.so",
        "jre/lib/aarch64/server/libjvm.so",
        "jre/lib/aarch64/client/libjvm.so",
        "lib/arm/server/libjvm.so",
        "lib/arm/client/libjvm.so",
        "jre/lib/arm/server/libjvm.so",
        "jre/lib/arm/client/libjvm.so",
    )

    private val TRACKED_ENV_KEYS = listOf(
        "JAVA_HOME",
        "JDK_HOME",
        "LIBBLURAY_CP",
        "_JAVA_OPTIONS",
        "LD_LIBRARY_PATH",
        "LIBBLURAY_CACHE_ROOT",
        "LIBBLURAY_PERSISTENT_ROOT",
        "TMPDIR",
    )

    data class DiscoveredJre(
        val javaHome: File,
        val jvmLibrary: File,
    )

    data class DiscoveredBdjJars(
        val j2seJar: File,
        val awtJar: File?,
    )

    fun runtimeBaseDir(context: Context): File = File(context.filesDir, "bluray_runtime")
    fun jreRootDir(context: Context): File = File(runtimeBaseDir(context), "jre")
    fun bdjJarsDir(context: Context): File = File(runtimeBaseDir(context), "bdj")
    fun cacheRootDir(context: Context): File = File(runtimeBaseDir(context), "cache")
    fun persistentRootDir(context: Context): File = File(runtimeBaseDir(context), "persistent")
    fun tmpRootDir(context: Context): File = File(context.cacheDir, "bdj_tmp")

    /**
     * Synchronous early bootstrap called from `MainActivity.onCreate()` BEFORE
     * Flutter / `MediaKit.ensureInitialized()` loads `libmpv.so`.
     * Never throws so Activity launch cannot be disrupted.
     */
    fun bootstrapEnvironment(context: Context): Map<String, String> {
        return try {
            applyEnvironment(context = context)
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    /**
     * Applies process-level POSIX environment variables via `android.system.Os.setenv`
     * so `libbluray` (inside `libmpv.so`) discovers Android BD-J runtime paths immediately.
     */
    fun applyEnvironment(
        context: Context,
        customJavaHome: String? = null,
        customBdjClasspath: String? = null,
        customCacheDir: String? = null,
        customPersistentDir: String? = null,
        extraJavaOptions: String? = null,
    ): Map<String, String> {
        val cacheDir = resolveWritableDir(customCacheDir, cacheRootDir(context))
        val persistentDir = resolveWritableDir(customPersistentDir, persistentRootDir(context))
        val tmpDir = resolveWritableDir(null, tmpRootDir(context))

        setEnv("LIBBLURAY_CACHE_ROOT", cacheDir.absolutePath)
        setEnv("LIBBLURAY_PERSISTENT_ROOT", persistentDir.absolutePath)
        if (Os.getenv("TMPDIR").isNullOrBlank()) {
            setEnv("TMPDIR", tmpDir.absolutePath)
        }

        val discoveredJre = discoverJre(context, customJavaHome)
        val discoveredJars = discoverBdjJars(context, customBdjClasspath, discoveredJre?.javaHome)

        if (discoveredJars != null) {
            // Passing the exact libbluray-j2se-*.jar path avoids strict version-name
            // mismatch when LIBBLURAY_CP is a trailing-slash directory; libbluray
            // still derives the sibling libbluray-awt-j2se-*.jar automatically.
            setEnv("LIBBLURAY_CP", discoveredJars.j2seJar.absolutePath)
        } else if (!customBdjClasspath.isNullOrBlank()) {
            val f = File(customBdjClasspath.trim())
            if (f.exists()) {
                setEnv("LIBBLURAY_CP", f.absolutePath)
            }
        }

        if (discoveredJre != null) {
            val homePath = discoveredJre.javaHome.absolutePath
            setEnv("JAVA_HOME", homePath)
            setEnv("JDK_HOME", homePath)
            setEnv(
                "_JAVA_OPTIONS",
                buildJavaOptions(tmpDir, extraJavaOptions),
            )
            updateLdLibraryPath(context, discoveredJre.jvmLibrary)
        }

        return snapshotTrackedEnv()
    }

    fun setEnv(name: String, value: String): Boolean {
        val cleanName = name.trim()
        if (cleanName.isEmpty()) return false
        return try {
            Os.setenv(cleanName, value, true)
            true
        } catch (_: Throwable) {
            false
        }
    }

    /**
     * Enforces Android 14+ Safer Dynamic Code Loading & W^X read-only permissions
     * on an extracted BD-J JRE / JAR directory (`0555` on `.so`, `0444` on `.jar`/`modules`).
     * Strictly confined to `context.filesDir` and `context.cacheDir`.
     */
    fun prepareExtractedRuntime(context: Context, targetPath: String): Map<String, Any> {
        val target = File(targetPath.trim())
        if (!target.exists()) {
            return mapOf("ok" to false, "error" to "PATH_NOT_FOUND")
        }
        val canonicalTarget = target.canonicalFile
        val allowedRoots = listOf(context.filesDir.canonicalFile, context.cacheDir.canonicalFile)
        val inAllowedRoot = allowedRoots.any { root ->
            canonicalTarget == root ||
                canonicalTarget.path.startsWith(root.path + File.separator)
        }
        if (!inAllowedRoot) {
            return mapOf("ok" to false, "error" to "PATH_OUTSIDE_APP_STORAGE")
        }

        var soCount = 0
        var jarCount = 0
        var failedCount = 0

        canonicalTarget.walkTopDown().forEach { entry ->
            try {
                if (entry.isDirectory) {
                    Os.chmod(entry.absolutePath, MODE_DIR_RWX)
                } else if (entry.isFile) {
                    val lower = entry.name.lowercase()
                    when {
                        lower.endsWith(".so") || lower.contains(".so.") -> {
                            Os.chmod(entry.absolutePath, MODE_SO_RX)
                            soCount++
                        }
                        lower.endsWith(".jar") || lower == "modules" -> {
                            Os.chmod(entry.absolutePath, MODE_JAR_RO)
                            jarCount++
                        }
                    }
                }
            } catch (_: Throwable) {
                failedCount++
            }
        }

        return mapOf(
            "ok" to (failedCount == 0),
            "path" to canonicalTarget.absolutePath,
            "soCount" to soCount,
            "jarCount" to jarCount,
            "failedCount" to failedCount,
        )
    }

    fun describeRuntimePaths(context: Context): Map<String, Any?> {
        val nativeLibDir = context.applicationInfo.nativeLibraryDir.orEmpty()
        val libmpvFile = if (nativeLibDir.isNotEmpty()) {
            File(nativeLibDir, "libmpv.so").takeIf { it.isFile }
        } else {
            null
        }
        val extractNativeLibs =
            (context.applicationInfo.flags and ApplicationInfo.FLAG_EXTRACT_NATIVE_LIBS) != 0
        val jre = discoverJre(context, null)
        val jars = discoverBdjJars(context, null, jre?.javaHome)

        return mapOf(
            "sdkInt" to Build.VERSION.SDK_INT,
            "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
            "nativeLibraryDir" to nativeLibDir,
            "filesDir" to context.filesDir.absolutePath,
            "cacheDir" to context.cacheDir.absolutePath,
            "blurayRuntimeDir" to runtimeBaseDir(context).absolutePath,
            "jreDir" to jreRootDir(context).absolutePath,
            "bdjDir" to bdjJarsDir(context).absolutePath,
            "bdjCacheDir" to cacheRootDir(context).absolutePath,
            "bdjPersistentDir" to persistentRootDir(context).absolutePath,
            "bdjTmpDir" to tmpRootDir(context).absolutePath,
            "libmpvPath" to libmpvFile?.absolutePath,
            "extractNativeLibs" to extractNativeLibs,
            "discoveredJavaHome" to jre?.javaHome?.absolutePath,
            "discoveredJvmLibPath" to jre?.jvmLibrary?.absolutePath,
            "discoveredBdjJarPath" to jars?.j2seJar?.absolutePath,
            "discoveredBdjAwtJarPath" to jars?.awtJar?.absolutePath,
            "appliedEnv" to snapshotTrackedEnv(),
        )
    }

    private fun resolveWritableDir(customPath: String?, fallback: File): File {
        val dir = if (!customPath.isNullOrBlank()) File(customPath.trim()) else fallback
        try {
            if (!dir.exists()) dir.mkdirs()
        } catch (_: Throwable) {}
        return dir
    }

    private fun buildJavaOptions(tmpDir: File, extraJavaOptions: String?): String {
        val parts = mutableListOf<String>()
        val extra = extraJavaOptions?.trim().orEmpty()
        if (!extra.contains("-Xint")) {
            parts.add("-Xint")
        }
        if (!extra.contains("-Djava.io.tmpdir=")) {
            parts.add("-Djava.io.tmpdir=${tmpDir.absolutePath}")
        }
        if (!extra.contains("-XX:ErrorFile=")) {
            parts.add("-XX:ErrorFile=${File(tmpDir, "hs_err_pid%p.log").absolutePath}")
        }
        if (extra.isNotEmpty()) {
            parts.add(extra)
        }
        return parts.joinToString(" ")
    }

    private fun updateLdLibraryPath(context: Context, jvmLibrary: File) {
        val jvmServerDir = jvmLibrary.parentFile?.absolutePath
        val jvmArchOrLibDir = jvmLibrary.parentFile?.parentFile?.absolutePath
        val nativeLibDir = context.applicationInfo.nativeLibraryDir
        val existing = Os.getenv("LD_LIBRARY_PATH").orEmpty()
            .split(':')
            .map { it.trim() }
            .filter { it.isNotEmpty() }

        val merged = LinkedHashSet<String>()
        if (!jvmServerDir.isNullOrEmpty()) merged.add(jvmServerDir)
        if (!jvmArchOrLibDir.isNullOrEmpty()) merged.add(jvmArchOrLibDir)
        if (!nativeLibDir.isNullOrEmpty()) merged.add(nativeLibDir)
        merged.addAll(existing)

        if (merged.isNotEmpty()) {
            setEnv("LD_LIBRARY_PATH", merged.joinToString(":"))
        }
    }

    private fun discoverJre(context: Context, customJavaHome: String?): DiscoveredJre? {
        val roots = mutableListOf<File>()
        if (!customJavaHome.isNullOrBlank()) {
            roots.add(File(customJavaHome.trim()))
        }
        roots.add(jreRootDir(context))
        roots.add(File(context.filesDir, "bdj/jre"))
        roots.add(File(context.filesDir, "j2re-image"))
        Os.getenv("JAVA_HOME")?.trim()?.takeIf { it.isNotEmpty() }?.let {
            roots.add(File(it))
        }

        for (root in roots) {
            findJreInRoot(root)?.let { return it }
        }
        return null
    }

    private fun findJreInRoot(root: File): DiscoveredJre? {
        if (!root.isDirectory) return null
        findJvmInHome(root)?.let { return DiscoveredJre(root, it) }
        val children = root.listFiles()?.filter { it.isDirectory }?.sortedBy { it.name } ?: return null
        for (child in children) {
            findJvmInHome(child)?.let { return DiscoveredJre(child, it) }
        }
        return null
    }

    private fun findJvmInHome(home: File): File? {
        for (rel in JVM_RELATIVE_PATHS) {
            val candidate = File(home, rel)
            if (candidate.isFile) return candidate
        }
        return null
    }

    private fun discoverBdjJars(
        context: Context,
        customClasspath: String?,
        discoveredJavaHome: File?,
    ): DiscoveredBdjJars? {
        if (!customClasspath.isNullOrBlank()) {
            val custom = File(customClasspath.trim())
            if (custom.isFile && custom.name.lowercase().endsWith(".jar")) {
                return pairAwtJar(custom)
            }
            if (custom.isDirectory) {
                findJ2seJarInDir(custom)?.let { return it }
            }
        }

        val searchDirs = mutableListOf(
            bdjJarsDir(context),
            File(context.filesDir, "bdj"),
        )
        if (discoveredJavaHome != null) {
            searchDirs.add(discoveredJavaHome)
            searchDirs.add(File(discoveredJavaHome, "lib"))
        }

        for (dir in searchDirs) {
            findJ2seJarInDir(dir)?.let { return it }
        }
        return null
    }

    private fun findJ2seJarInDir(dir: File): DiscoveredBdjJars? {
        if (!dir.isDirectory) return null
        val j2se = dir.listFiles()
            ?.filter {
                it.isFile &&
                    it.name.lowercase().startsWith("libbluray-j2se") &&
                    it.name.lowercase().endsWith(".jar")
            }
            ?.sortedByDescending { it.name }
            ?.firstOrNull()
            ?: return null
        return pairAwtJar(j2se)
    }

    private fun pairAwtJar(j2seJar: File): DiscoveredBdjJars {
        val parent = j2seJar.parentFile ?: return DiscoveredBdjJars(j2seJar, null)
        val exactName = j2seJar.name.replaceFirst("libbluray-j2se", "libbluray-awt-j2se", ignoreCase = true)
        val exactAwt = File(parent, exactName).takeIf { it.isFile }
        if (exactAwt != null) {
            return DiscoveredBdjJars(j2seJar, exactAwt)
        }
        val fallbackAwt = parent.listFiles()
            ?.firstOrNull {
                it.isFile &&
                    it.name.lowercase().startsWith("libbluray-awt-j2se") &&
                    it.name.lowercase().endsWith(".jar")
            }
        return DiscoveredBdjJars(j2seJar, fallbackAwt)
    }

    private fun snapshotTrackedEnv(): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        for (key in TRACKED_ENV_KEYS) {
            val value = Os.getenv(key)
            if (!value.isNullOrEmpty()) {
                out[key] = value
            }
        }
        return out
    }
}
