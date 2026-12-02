package com.brisk.porta

import android.Manifest
import android.content.Context
import android.content.ActivityNotFoundException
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
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.Paths
import java.nio.file.attribute.BasicFileAttributes

/** Bounded, read-only views of mounted shared volumes in the opt-in debug app. */
internal class SharedStorage(private val activity: Context) {
    private val available by lazy {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
                .requestedPermissions.orEmpty().contains(Manifest.permission.MANAGE_EXTERNAL_STORAGE)
    }

    fun granted() = available && Environment.isExternalStorageManager()

    data class Volume(val root: Path, val name: String, val removable: Boolean, val readOnly: Boolean)

    fun mountedVolumes(): List<Volume> =
        activity.getSystemService(StorageManager::class.java).storageVolumes.mapNotNull { volume ->
            val state = volume.state
            if (state != Environment.MEDIA_MOUNTED && state != Environment.MEDIA_MOUNTED_READ_ONLY) {
                return@mapNotNull null
            }
            val directory = volume.directory ?: return@mapNotNull null
            try {
                val root = directory.toPath().toRealPath()
                if (!Files.isReadable(root)) return@mapNotNull null
                Volume(root, volume.getDescription(activity), volume.isRemovable, state == Environment.MEDIA_MOUNTED_READ_ONLY)
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            }
        }

    // Keep the entire top-level Android directory out of this browser,
    // including data, obb, and media. Never traverse filesystem aliases.
    fun inScope(path: Path, root: Path): Boolean =
        path.startsWith(root) &&
            (path == root || !root.relativize(path).getName(0).toString().equals("Android", ignoreCase = true))

    fun resolve(raw: String?, volumes: List<Volume>): Pair<Path, Volume> {
        val uri = Uri.parse(raw ?: throw SecurityException())
        if (uri.scheme != "file" || !uri.authority.isNullOrEmpty() || uri.query != null || uri.fragment != null) {
            throw SecurityException()
        }
        val path = Paths.get(uri.path ?: throw SecurityException())
        if (!path.isAbsolute || path.normalize() != path) throw SecurityException()
        val volume = volumes.firstOrNull { inScope(path, it.root) } ?: throw SecurityException()
        if (path.toRealPath() != path) throw SecurityException()
        return path to volume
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
        val (path, _) = resolve(uri.toString(), mountedVolumes())
        val attributes = Files.readAttributes(path, BasicFileAttributes::class.java, NOFOLLOW_LINKS)
        if (!attributes.isRegularFile || !Files.isReadable(path)) throw IOException()
        return entry(path, attributes)
    }

    fun openReadOnly(uri: Uri): ParcelFileDescriptor {
        if (!granted()) throw SecurityException()
        val (path, _) = resolve(uri.toString(), mountedVolumes())
        // NONBLOCK avoids waiting on a named pipe replaced between listing and open.
        val fd = Os.open(path.toString(), OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or
            OsConstants.O_NONBLOCK or OsConstants.O_CLOEXEC, 0)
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
        try {
            activity.startActivity(Intent(
                Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                Uri.fromParts("package", activity.packageName, null),
            ))
        } catch (_: ActivityNotFoundException) {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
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
                } catch (_: Exception) {
                    result.error("settings_unavailable", "Android storage settings could not be opened.", null)
                }
            }
            else -> Thread {
                val response = runCatching {
                    if (!granted()) throw SecurityException()
                    val volumes = mountedVolumes()
                    when (call.method) {
                        "sharedStorageRoots" -> volumes.map { volume ->
                            mapOf(
                                "uri" to Uri.fromFile(volume.root.toFile()).toString(),
                                "name" to volume.name,
                                "directory" to true,
                                "removable" to volume.removable,
                                "readOnly" to volume.readOnly,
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
                        onFailure = {
                            val code = if (granted()) "storage_unavailable" else "storage_access_required"
                            result.error(code, "Shared storage could not be read.", null)
                        },
                    )
                }
            }.start()
        }
    }
}
