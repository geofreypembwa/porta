package com.brisk.porta

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import android.os.storage.StorageManager
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.Paths
import java.nio.file.attribute.BasicFileAttributes

/** Bounded, read-only views of mounted shared volumes, available once the person turns on All files access. */
internal class SharedStorage(private val activity: Context) {
    private val available by lazy {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
                .requestedPermissions.orEmpty().contains(Manifest.permission.MANAGE_EXTERNAL_STORAGE)
    }

    fun granted() =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            available &&
            Environment.isExternalStorageManager()

    data class Volume(
        val id: String,
        val root: Path,
        val name: String,
        val primary: Boolean,
        val removable: Boolean,
        val readOnly: Boolean,
    )

    fun mountedVolumes(): List<Volume> =
        activity.getSystemService(StorageManager::class.java).storageVolumes.mapNotNull { volume ->
            val state = volume.state
            if (state != Environment.MEDIA_MOUNTED && state != Environment.MEDIA_MOUNTED_READ_ONLY) {
                return@mapNotNull null
            }
            val directory = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                volume.directory
            } else {
                null
            } ?: return@mapNotNull null
            try {
                val root = directory.toPath().toRealPath()
                if (!Files.isReadable(root)) return@mapNotNull null
                val id = if (volume.isPrimary) "primary" else volume.uuid ?: root.toString()
                Volume(
                    id = id,
                    root = root,
                    name = volume.getDescription(activity),
                    primary = volume.isPrimary,
                    removable = volume.isRemovable,
                    readOnly = state == Environment.MEDIA_MOUNTED_READ_ONLY,
                )
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            }
        }

    fun describedVolumes(): List<Map<String, Any?>> {
        val grantedNow = granted()
        val readable = if (grantedNow) mountedVolumes() else emptyList()
        val downloads = if (grantedNow) downloadsDirectory(readable)?.let { Uri.fromFile(it.toFile()).toString() } else null
        val readableById = readable.associateBy { it.id }
        return activity.getSystemService(StorageManager::class.java).storageVolumes.mapNotNull { volume ->
            val state = volume.state
            if (state != Environment.MEDIA_MOUNTED && state != Environment.MEDIA_MOUNTED_READ_ONLY) {
                return@mapNotNull null
            }
            val volumeId = if (volume.isPrimary) "primary" else volume.uuid
            val readableVolume = volumeId?.let { readableById[it] }
            mapOf(
                "id" to (readableVolume?.root?.toString() ?: volumeId ?: volume.getDescription(activity)),
                "volumeId" to volumeId,
                "name" to volume.getDescription(activity),
                "primary" to volume.isPrimary,
                "removable" to volume.isRemovable,
                "readOnly" to (state == Environment.MEDIA_MOUNTED_READ_ONLY),
                "rootUri" to readableVolume?.let { Uri.fromFile(it.root.toFile()).toString() },
                "downloadsUri" to if (volume.isPrimary) downloads else null,
            )
        }
    }

    fun downloadsDirectory(volumes: List<Volume> = mountedVolumes()): Path? {
        val primary = volumes.firstOrNull { it.primary } ?: return null
        val candidates = listOf(
            primary.root.resolve(Environment.DIRECTORY_DOWNLOADS),
            primary.root.resolve("Downloads"),
        )
        for (candidate in candidates) {
            try {
                val real = candidate.toRealPath(NOFOLLOW_LINKS)
                if (inScope(real, primary.root) && Files.isDirectory(real) && Files.isReadable(real)) {
                    return real
                }
            } catch (_: IOException) {
                // Ignore missing or unreadable directory candidates.
            } catch (_: SecurityException) {
                // Ignore out-of-scope or restricted candidates.
            }
        }
        return null
    }

    // Keep the entire top-level Android directory out of this browser,
    // including data, obb, and media. Never traverse filesystem aliases.
    fun inScope(path: Path, root: Path): Boolean =
        path.startsWith(root) &&
            (path == root || !root.relativize(path).getName(0).toString().equals("Android", ignoreCase = true))

    // The one exception to the rule above, off until asked for in Gallery's
    // Choose folders: pictures and videos that apps such as WhatsApp keep under
    // Android/media. They are indexed and opened; folders there are not browsed.
    private val appMediaFlag get() = File(activity.noBackupFilesDir, "app-media")

    var appMedia: Boolean
        get() = appMediaFlag.exists()
        set(value) {
            if (value) appMediaFlag.createNewFile() else appMediaFlag.delete()
        }

    fun appMediaFolder(root: Path): Path = root.resolve("Android").resolve("media")

    fun inAppMedia(path: Path, root: Path) = appMedia && path.startsWith(appMediaFolder(root))

    fun resolve(raw: String?, volumes: List<Volume>, appMediaToo: Boolean = false): Pair<Path, Volume> {
        val uri = Uri.parse(raw ?: throw SecurityException())
        if (uri.scheme != "file" || !uri.authority.isNullOrEmpty() || uri.query != null || uri.fragment != null) {
            throw SecurityException()
        }
        val path = Paths.get(uri.path ?: throw SecurityException())
        if (!path.isAbsolute || path.normalize() != path) throw SecurityException()
        val volume = volumes.firstOrNull { inScope(path, it.root) || (appMediaToo && inAppMedia(path, it.root)) }
            ?: throw SecurityException()
        if (path.toRealPath() != path) throw SecurityException()
        return path to volume
    }

    /** A file that may be read: outside Android/media any, inside it a picture or video. */
    private fun resolveFile(raw: String, volumes: List<Volume>): Path {
        val (path, volume) = resolve(raw, volumes, appMediaToo = true)
        if (!inScope(path, volume.root) && !DeviceIndex.isMedia(path.fileName.toString())) {
            throw SecurityException()
        }
        return path
    }

    private fun entry(path: Path, attributes: BasicFileAttributes, name: String = path.fileName.toString()): Map<String, Any?> =
        mapOf(
            "uri" to Uri.fromFile(path.toFile()).toString(),
            "name" to name,
            "directory" to attributes.isDirectory,
            "byteLength" to if (attributes.isRegularFile) attributes.size() else null,
            "modified" to attributes.lastModifiedTime().toMillis().takeIf { it > 0 },
        )

    private fun list(path: Path, root: Path, offset: Int): Map<String, Any?> =
        Files.newDirectoryStream(path).use { children ->
            val iterator = children.iterator()
            var skipped = 0
            while (skipped < offset && iterator.hasNext()) {
                iterator.next()
                skipped++
            }
            var scanned = 0
            val entries = ArrayList<Map<String, Any?>>()
            while (scanned < 400 && iterator.hasNext()) {
                val child = iterator.next()
                scanned++
                if (!inScope(child, root)) continue
                try {
                    val attributes = Files.readAttributes(child, BasicFileAttributes::class.java, NOFOLLOW_LINKS)
                    if (attributes.isDirectory || attributes.isRegularFile) entries.add(entry(child, attributes))
                } catch (_: IOException) {
                    // An entry can disappear while the device is being browsed.
                } catch (_: SecurityException) {
                    // An unreadable entry does not prevent browsing its siblings.
                }
            }
            mapOf("entries" to entries, "nextOffset" to if (iterator.hasNext()) skipped + scanned else null)
        }

    fun describe(uri: Uri): Map<String, Any?> {
        if (!granted()) throw SecurityException()
        val path = resolveFile(uri.toString(), mountedVolumes())
        val attributes = Files.readAttributes(path, BasicFileAttributes::class.java, NOFOLLOW_LINKS)
        if (!attributes.isRegularFile || !Files.isReadable(path)) throw IOException()
        return entry(path, attributes)
    }

    fun openReadOnly(uri: Uri): ParcelFileDescriptor {
        if (!granted()) throw SecurityException()
        val path = resolveFile(uri.toString(), mountedVolumes())
        // NONBLOCK avoids waiting on a named pipe replaced between listing and open.
        val closeOnExec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            OsConstants.O_CLOEXEC
        } else {
            0
        }
        val fd = Os.open(path.toString(), OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or
            OsConstants.O_NONBLOCK or closeOnExec, 0)
        try {
            if (!OsConstants.S_ISREG(Os.fstat(fd).st_mode)) throw IOException()
            val descriptor = ParcelFileDescriptor.dup(fd)
            try {
                // Validate the opened object too, including changes to a parent directory.
                if (!granted() || Os.readlink("/proc/self/fd/${descriptor.fd}") != path.toString()) {
                    throw SecurityException()
                }
                return descriptor
            } catch (error: Exception) {
                descriptor.close()
                throw error
            }
        } finally {
            Os.close(fd)
        }
    }

    private fun settings() {
        // From an Activity the page opens on top of PORTA and Back returns here.
        // Any other context needs a new task or Android refuses to start it.
        fun open(intent: Intent) {
            if (activity !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(intent)
        }
        try {
            open(Intent(
                Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                Uri.fromParts("package", activity.packageName, null),
            ))
        } catch (_: ActivityNotFoundException) {
            open(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
        }
    }

    fun accessStatus() = if (granted()) "granted" else if (available) "limited" else "unavailable"

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sharedStorageStatus" -> result.success(accessStatus())
            "sharedStorageSettings" -> {
                if (!available) {
                    result.error("storage_unavailable", "This build only supports limited access.", null)
                    return
                }
                try {
                    settings()
                    result.success(null)
                } catch (error: Exception) {
                    // The class name only (no paths or file names) so a failure can be told apart.
                    result.error(
                        "settings_unavailable",
                        "Android storage settings could not be opened.",
                        error.javaClass.simpleName,
                    )
                }
            }
            else -> Thread {
                val response = runCatching {
                    if (!granted()) throw SecurityException()
                    val volumes = mountedVolumes()
                    when (call.method) {
                        "sharedStorageRoots" -> {
                            val downloadsUri = downloadsDirectory(volumes)?.let { Uri.fromFile(it.toFile()).toString() }
                            volumes.map { volume ->
                                mapOf(
                                    "id" to volume.id,
                                    "uri" to Uri.fromFile(volume.root.toFile()).toString(),
                                    "name" to volume.name,
                                    "directory" to true,
                                    "primary" to volume.primary,
                                    "removable" to volume.removable,
                                    "readOnly" to volume.readOnly,
                                    if (volume.primary && downloadsUri != null) {
                                        "downloadsUri" to downloadsUri
                                    } else {
                                        "downloadsUri" to null
                                    },
                                )
                            }
                        }
                        "sharedStorageDownloads" -> {
                            val downloads = downloadsDirectory(volumes)
                                ?: throw IOException("Downloads folder unavailable")
                            mapOf(
                                "uri" to Uri.fromFile(downloads.toFile()).toString(),
                                "name" to "Downloads",
                                "directory" to true,
                            )
                        }
                        "sharedStorageFolder" -> {
                            val (path, volume) = resolve(call.argument<String>("uri"), volumes)
                            val offset = call.argument<Int>("offset") ?: 0
                            if (offset < 0) throw IllegalArgumentException()
                            list(path, volume.root, offset)
                        }
                        else -> error("Unexpected storage request")
                    }
                }
                Handler(Looper.getMainLooper()).post {
                    response.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { error ->
                            val code = when {
                                !granted() -> "storage_access_required"
                                call.method == "sharedStorageDownloads" -> "downloads_unavailable"
                                error is IOException -> "storage_unavailable"
                                else -> "storage_unavailable"
                            }
                            result.error(code, "Shared storage could not be read.", null)
                        },
                    )
                }
            }.start()
        }
    }
}
