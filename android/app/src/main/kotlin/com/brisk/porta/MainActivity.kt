package com.brisk.porta

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    private val sharedStorage by lazy { SharedStorage(this) }
    private var fileChannel: MethodChannel? = null
    private var pendingSelection: MethodChannel.Result? = null
    private var pendingCreateContents: String? = null
    private var selectedUri: Uri? = null
    private val batchUris = mutableSetOf<Uri>()
    private var sharedUri: Uri? = null
    private var mediaUri: Uri? = null
    private var volumeCallback: StorageManager.StorageVolumeCallback? = null
    private var videoSupport: VideoSupport? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        acceptSharedIntent(intent)
        fileChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "porta/file_picker")
        videoSupport = VideoSupport(this, flutterEngine.dartExecutor.binaryMessenger, sharedStorage)
        if (Build.VERSION.SDK_INT >= 30 && volumeCallback == null) {
            val callback = object : StorageManager.StorageVolumeCallback() {
                override fun onStateChanged(volume: StorageVolume) {
                    fileChannel?.invokeMethod("storageVolumesChanged", null)
                }
            }
            getSystemService(StorageManager::class.java).registerStorageVolumeCallback(mainExecutor, callback)
            volumeCallback = callback
        }
        fileChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "deviceIndexStatus", "deviceIndexPage", "deviceIndexStart",
                "deviceIndexCancel", "deviceIndexClear", "deviceIndexHidden", "deviceIndexExclude" ->
                    DeviceIndex.get(applicationContext).handle(call, result)
                "sharedStorageStatus", "sharedStorageSettings", "sharedStorageRoots",
                "sharedStorageDownloads", "sharedStorageFolder" -> sharedStorage.handle(call, result)
                "pickFile" -> openDocument(result, call.argument<Boolean>("downloads") == true)
                "pickFiles" -> openDocument(result, downloads = false, multiple = true)
                "createTextFile" -> openCreateDocument(
                    result,
                    suggestedName = call.argument<String>("suggestedName") ?: "playlist.m3u8",
                    mimeType = call.argument<String>("mimeType") ?: "audio/x-mpegurl",
                    contents = call.argument<String>("contents") ?: "",
                )
                "pickFolder" -> openTree(result, call.argument<String>("volume"))
                "revokeTree" -> revokeTree(call.argument<String>("uri"), result)
                "storageVolumes" -> result.success(storageVolumes().map { volume ->
                    mapOf(
                        "id" to volumeId(volume),
                        "name" to volume.getDescription(this),
                        "primary" to volume.isPrimary,
                        "removable" to volume.isRemovable,
                    )
                })
                "listRoots", "listFolder" -> browseStorage(call, result)
                "closeBatch" -> {
                    batchUris.clear()
                    result.success(null)
                }
                "shareFiles" -> shareFiles(call, result)
                "takeSharedFile" -> takeSharedFile(result)
                "reopenFile" -> reopenFile(call, result)
                "retainFile" -> retainFile(call, result)
                "pruneGrants" -> {
                    val keep = call.argument<List<String>>("keep")
                    if (keep == null || !pruneGrants(keep.toSet())) {
                        result.error("grant_cleanup_failed", "Saved file access could not be removed.", null)
                    } else {
                        result.success(null)
                    }
                }
                "readPrefix", "stageFile", "stagePdf" -> readDocument(call, result)
                "openMedia" -> openMedia(call, result)
                "releaseSelection" -> {
                    val uri = call.argument<String>("uri")
                    if (selectedUri?.toString() == uri) selectedUri = null
                    if (mediaUri?.toString() == uri) mediaUri = null
                    result.success(null)
                }
                "closeMedia" -> {
                    val fd = call.argument<Int>("fd")
                    if (fd != null) mediaDescriptors.remove(fd)?.let(::closeDescriptor)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The audio service can retain the Flutter engine after this Activity leaves.
        if (Build.VERSION.SDK_INT >= 30) {
            volumeCallback?.let { getSystemService(StorageManager::class.java).unregisterStorageVolumeCallback(it) }
            volumeCallback = null
        }
        fileChannel?.setMethodCallHandler(Companion::closeDetachedMedia)
        fileChannel = null
        videoSupport?.dispose()
        videoSupport = null
        pendingSelection = null
        pendingCreateContents = null
        selectedUri = null
        batchUris.clear()
        mediaUri = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onPictureInPictureModeChanged(active: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(active, newConfig)
        videoSupport?.pipChanged(active)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        videoSupport?.userLeaving()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        acceptSharedIntent(intent)
        if (sharedUri != null) fileChannel?.invokeMethod("sharedFileAvailable", null)
    }

    private fun acceptSharedIntent(intent: Intent?) {
        val uri = intent?.data
        if (intent?.action == Intent.ACTION_VIEW && uri?.scheme == "content") {
            sharedUri = uri
            // Consume this launch request only once for this Activity.
            intent.data = null
        }
    }

    /// Opens the system share sheet for the given files. content:// URIs
    /// are shared as they are. file:// URIs go through a FileProvider that
    /// grants read access to just those files for this share.
    private fun shareFiles(call: MethodCall, result: MethodChannel.Result) {
        val items = call.argument<List<String>>("uris")
        if (items.isNullOrEmpty()) {
            result.success(false)
            return
        }
        try {
            val shared = items.map { text ->
                val uri = Uri.parse(text)
                when (uri.scheme) {
                    "content" -> uri
                    "file" -> shareLocalFile(uri)
                    else -> throw IllegalArgumentException("Unsupported share reference")
                }
            }
            if (shared.isEmpty()) {
                result.success(false)
                return
            }
            val intent = Intent(if (shared.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE)
                .setType(if (shared.size == 1) contentResolver.getType(shared[0]) ?: "*/*" else "*/*")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (shared.size == 1) {
                intent.putExtra(Intent.EXTRA_STREAM, shared[0])
            } else {
                intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(shared))
            }
            val clip = ClipData.newUri(contentResolver, "PORTA", shared[0])
            shared.drop(1).forEach { clip.addItem(ClipData.Item(it)) }
            intent.clipData = clip
            startActivity(Intent.createChooser(intent, null))
            result.success(true)
        } catch (error: ActivityNotFoundException) {
            result.success(false)
        } catch (error: IllegalArgumentException) {
            result.success(false)
        } catch (error: SecurityException) {
            result.success(false)
        } catch (error: java.io.IOException) {
            result.success(false)
        }
    }

    private fun shareLocalFile(uri: Uri): Uri {
        val file = File(requireNotNull(uri.path)).canonicalFile
        val roots = if (Build.VERSION.SDK_INT >= 30) {
            storageVolumes().mapNotNull { it.directory?.canonicalFile }
        } else {
            @Suppress("DEPRECATION")
            listOf(Environment.getExternalStorageDirectory().canonicalFile)
        }
        require(file.isFile && file.canRead() && roots.any { file.toPath().startsWith(it.toPath()) })
        return FileProvider.getUriForFile(this, "$packageName.shares", file)
    }

    private fun takeSharedFile(result: MethodChannel.Result) {
        val uri = sharedUri
        if (uri == null) {
            result.success(null)
            return
        }
        sharedUri = null
        describeSelection(uri, result, temporary = true)
    }

    private fun reopenFile(call: MethodCall, result: MethodChannel.Result) {
        val requested = call.argument<String>("uri")?.let(Uri::parse)
        if (requested?.scheme == "file") {
            val channel = fileChannel
            Thread {
                val details = runCatching { sharedStorage.describe(requested) }.getOrNull()
                runOnUiThread {
                    if (channel != null && fileChannel === channel) {
                        if (details != null) selectedUri = Uri.parse(details["uri"] as String)
                        result.success(details)
                    }
                }
            }.start()
            return
        }
        val uri = requested?.takeIf {
            it.scheme == "content" && (
                it in batchUris || hasTreeAccess(it) ||
                contentResolver.persistedUriPermissions.any { grant ->
                    grant.isReadPermission && grant.uri == it
                }
            )
        }
        if (uri == null) {
            result.success(null)
            return
        }
        describeSelection(uri, result)
    }

    private fun retainFile(call: MethodCall, result: MethodChannel.Result) {
        val uri = call.argument<String>("uri")?.let(Uri::parse)
        if (uri == null || uri.scheme != "content") {
            result.success(false)
            return
        }
        if (hasTreeAccess(uri)) {
            result.success(true)
            return
        }
        if (uri != selectedUri && uri !in batchUris &&
            contentResolver.persistedUriPermissions.none { it.isReadPermission && it.uri == uri }
        ) {
            result.success(false)
            return
        }
        val retained = try {
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            true
        } catch (_: SecurityException) {
            false
        }
        result.success(retained)
    }

    private fun pruneGrants(keep: Set<String>): Boolean {
        return try {
            val obsolete = contentResolver.persistedUriPermissions
                .filter { it.isReadPermission && !DocumentsContract.isTreeUri(it.uri) && it.uri.toString() !in keep }
            for (permission in obsolete) {
                try {
                    contentResolver.releasePersistableUriPermission(
                        permission.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                } catch (_: SecurityException) {
                    // The provider may have already revoked this grant.
                }
            }
            contentResolver.persistedUriPermissions.none {
                it.isReadPermission && !DocumentsContract.isTreeUri(it.uri) && it.uri.toString() !in keep
            }
        } catch (_: SecurityException) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun openDocument(result: MethodChannel.Result, downloads: Boolean, multiple: Boolean = false) {
        if (pendingSelection != null) {
            result.error("picker_busy", "A document picker is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            if (downloads && Build.VERSION.SDK_INT >= 26) {
                putExtra(DocumentsContract.EXTRA_INITIAL_URI,
                    Uri.parse("content://com.android.externalstorage.documents/document/primary%3ADownload"))
            }
            type = "*/*"
            if (multiple) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        startPicker(intent, result, if (multiple) OPEN_MULTIPLE_REQUEST else OPEN_DOCUMENT_REQUEST)
    }

    private fun storageVolumes(): List<StorageVolume> =
        getSystemService(StorageManager::class.java).storageVolumes.filter {
            it.state == Environment.MEDIA_MOUNTED || it.state == Environment.MEDIA_MOUNTED_READ_ONLY
        }

    private fun volumeId(volume: StorageVolume): String? =
        if (volume.isPrimary) "primary" else volume.uuid

    private fun openCreateDocument(
        result: MethodChannel.Result,
        suggestedName: String,
        mimeType: String,
        contents: String,
    ) {
        if (pendingSelection != null) {
            result.error("picker_busy", "A document picker is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, suggestedName)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        }
        pendingCreateContents = contents
        startPicker(intent, result, CREATE_DOCUMENT_REQUEST)
    }

    private fun revokeTree(rawUri: String?, result: MethodChannel.Result) {
        val uri = rawUri?.let(Uri::parse)
        if (uri == null || uri.scheme != "content" || !DocumentsContract.isTreeUri(uri)) {
            result.success(false)
            return
        }
        val revoked = try {
            contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            true
        } catch (_: SecurityException) {
            false
        }
        result.success(revoked)
    }

    private fun openTree(result: MethodChannel.Result, volume: String?) {
        val storage = volume?.let { id -> storageVolumes().firstOrNull { volumeId(it) == id } }
        if (volume != null && storage == null) {
            result.error("volume_unavailable", "This storage volume is no longer available.", null)
            return
        }
        val picker = if (Build.VERSION.SDK_INT >= 29 && storage != null) {
            storage.createOpenDocumentTreeIntent()
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        }
        val intent = picker.apply {
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        }
        startPicker(intent, result, OPEN_TREE_REQUEST)
    }

    @Suppress("DEPRECATION")
    private fun startPicker(intent: Intent, result: MethodChannel.Result, request: Int) {
        if (pendingSelection != null) {
            result.error("picker_busy", "A document picker is already open.", null)
            return
        }
        pendingSelection = result
        try {
            startActivityForResult(intent, request)
        } catch (_: ActivityNotFoundException) {
            pendingSelection = null
            pendingCreateContents = null
            result.error("picker_unavailable", "No system document picker is available.", null)
        } catch (_: SecurityException) {
            pendingSelection = null
            pendingCreateContents = null
            result.error("picker_denied", "The system document picker could not be opened.", null)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode !in setOf(OPEN_DOCUMENT_REQUEST, OPEN_MULTIPLE_REQUEST, OPEN_TREE_REQUEST, CREATE_DOCUMENT_REQUEST)) return
        val result = pendingSelection ?: return
        if (resultCode != RESULT_OK) {
            pendingSelection = null
            pendingCreateContents = null
            result.success(if (requestCode == CREATE_DOCUMENT_REQUEST) false else null)
            return
        }
        if (requestCode == CREATE_DOCUMENT_REQUEST) {
            val contents = pendingCreateContents ?: ""
            pendingSelection = null
            pendingCreateContents = null
            val uri = data?.data
            if (uri?.scheme != "content") {
                result.error("invalid_selection", "No destination file was selected.", null)
                return
            }
            val channel = fileChannel
            Thread {
                val wrote = runCatching {
                    contentResolver.openOutputStream(uri, "wt")?.use { stream ->
                        stream.write(contents.toByteArray(Charsets.UTF_8))
                        stream.flush()
                    } ?: throw java.io.IOException("Destination could not be opened.")
                    true
                }
                runOnUiThread {
                    if (channel != null && channel === fileChannel) {
                        wrote.fold(
                            onSuccess = { result.success(true) },
                            onFailure = {
                                result.error("write_failed", "PORTA couldn't write the playlist file.", null)
                            },
                        )
                    }
                }
            }.start()
            return
        }
        if (requestCode == OPEN_MULTIPLE_REQUEST) {
            val items = data?.clipData
            val uris = if (items == null) listOfNotNull(data?.data)
                else (0 until minOf(items.itemCount, 100)).mapNotNull { items.getItemAt(it).uri }
            batchUris.clear()
            batchUris.addAll(uris.filter { it.scheme == "content" })
            val batch = batchUris.toList()
            val channel = fileChannel
            Thread {
                val details = batch.map { documentDetails(it) }
                runOnUiThread {
                    if (channel === fileChannel && pendingSelection === result) {
                        pendingSelection = null
                        result.success(details)
                    }
                }
            }.start()
            return
        }
        val uri = data?.data
        if (uri?.scheme != "content") {
            pendingSelection = null
            result.error("invalid_selection", "The document picker returned no file.", null)
            return
        }

        if (requestCode == OPEN_TREE_REQUEST) {
            pendingSelection = null
            try {
                if (!DocumentsContract.isTreeUri(uri)) throw SecurityException()
                contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                val channel = fileChannel
                Thread {
                    val entry = runCatching { rootEntry(uri) }
                    runOnUiThread {
                        if (channel != null && channel === fileChannel) {
                            entry.fold({ result.success(it) }, {
                                result.error("folder_unavailable", "The selected folder could not be read.", null)
                            })
                        }
                    }
                }.start()
            } catch (_: Exception) {
                result.error("folder_denied", "Saved folder access was not granted.", null)
            }
            return
        }
        describeSelection(uri, result, pickerResult = true)
    }

    private fun treeGrants(): List<Uri> = contentResolver.persistedUriPermissions
        .filter { it.isReadPermission && DocumentsContract.isTreeUri(it.uri) }
        .map { it.uri }

    private fun hasTreeAccess(uri: Uri): Boolean {
        if (!DocumentsContract.isTreeUri(uri)) return false
        return treeGrants().any { root ->
            root.authority == uri.authority &&
                DocumentsContract.getTreeDocumentId(root) == DocumentsContract.getTreeDocumentId(uri)
        }
    }

    private fun rootEntry(root: Uri): Map<String, Any?> {
        val id = DocumentsContract.getTreeDocumentId(root)
        val uri = DocumentsContract.buildDocumentUriUsingTree(root, id)
        val details = documentDetails(uri)
        return details + mapOf(
            "directory" to true,
            "treeId" to id,
            "name" to ((details["name"] as? String)?.takeUnless { it == "Unnamed file" }
                ?: id.substringAfterLast('/').substringAfterLast(':').ifBlank { "Shared folder" }),
        )
    }

    private fun browseStorage(call: MethodCall, result: MethodChannel.Result) {
        val channel = fileChannel
        Thread {
            val entries = runCatching {
                if (call.method == "listRoots") {
                    treeGrants().map(::rootEntry)
                } else {
                    val uri = call.argument<String>("uri")?.let(Uri::parse) ?: throw SecurityException()
                    if (uri.scheme != "content" || !hasTreeAccess(uri)) throw SecurityException()
                    listFolder(uri)
                }
            }
            runOnUiThread {
                if (channel != null && channel === fileChannel) {
                    entries.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("folder_unavailable", "This folder could not be read.", null) },
                    )
                }
            }
        }.start()
    }

    private fun listFolder(uri: Uri): List<Map<String, Any?>> {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(uri, DocumentsContract.getDocumentId(uri))
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE, DocumentsContract.Document.COLUMN_SIZE,
        )
        return contentResolver.query(children, columns, null, null, null)?.use { cursor ->
            buildList {
                while (size < 1000 && cursor.moveToNext()) {
                    val mime = cursor.getString(2)
                    add(mapOf(
                        "uri" to DocumentsContract.buildDocumentUriUsingTree(uri, cursor.getString(0)).toString(),
                        "name" to (cursor.getString(1) ?: "Unnamed file"),
                        "mimeType" to mime,
                        "byteLength" to if (cursor.isNull(3)) null else cursor.getLong(3),
                        "directory" to (mime == DocumentsContract.Document.MIME_TYPE_DIR),
                    ))
                }
            }
        } ?: throw java.io.IOException("Folder unavailable")
    }


    private fun describeSelection(
        uri: Uri,
        result: MethodChannel.Result,
        temporary: Boolean = false,
        pickerResult: Boolean = false,
    ) {
        val channel = fileChannel
        Thread {
            val details = documentDetails(uri, temporary)
            runOnUiThread {
                if (channel != null && channel === fileChannel &&
                    (!pickerResult || pendingSelection === result)
                ) {
                    if (pickerResult) pendingSelection = null
                    selectedUri = uri
                    result.success(details)
                }
            }
        }.start()
    }

    private fun documentDetails(uri: Uri, temporary: Boolean = false): Map<String, Any?> = try {
            val fields = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
            var name: String? = null
            var size: Long? = null
            contentResolver.query(uri, fields, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (nameColumn >= 0) name = cursor.getString(nameColumn)
                    if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) {
                        size = cursor.getLong(sizeColumn).takeIf { it >= 0 }
                    }
                }
            }
            mapOf(
                "name" to (name ?: "Unnamed file"),
                "byteLength" to size,
                "mimeType" to contentResolver.getType(uri),
                "uri" to uri.toString(),
                "temporary" to temporary,
            )
        } catch (_: Exception) {
            mapOf("uri" to uri.toString(), "temporary" to temporary)
        }

    private fun openMedia(call: MethodCall, result: MethodChannel.Result) {
        val requested = call.argument<String>("uri")
        val uri = listOfNotNull(selectedUri, mediaUri).firstOrNull { it.toString() == requested }
        val channel = fileChannel
        if (uri == null || channel == null) {
            result.error("invalid_read", "The selected media cannot be opened.", null)
            return
        }

        Thread {
            val descriptor = try {
                if (uri.scheme == "file") sharedStorage.openReadOnly(uri)
                else contentResolver.openFileDescriptor(uri, "r")
            } catch (_: Exception) {
                null
            }
            runOnUiThread {
                if (fileChannel !== channel) {
                    descriptor?.let(::closeDescriptor)
                } else if (descriptor == null || (uri != selectedUri && uri != mediaUri)) {
                    descriptor?.let(::closeDescriptor)
                    result.error("read_failed", "The selected media could not be opened.", null)
                } else {
                    mediaUri = uri
                    mediaDescriptors[descriptor.fd] = descriptor
                    result.success(descriptor.fd)
                }
            }
        }.start()
    }


    private fun readDocument(call: MethodCall, result: MethodChannel.Result) {
        val uri = selectedUri
        val limit = call.argument<Int>("limit")
        val pdf = call.method == "stagePdf"
        val stage = pdf || call.method == "stageFile"
        val maximum = when {
            pdf -> 256 * 1024 * 1024
            stage -> 24 * 1024 * 1024
            else -> 256
        }
        if (uri == null || call.argument<String>("uri") != uri.toString() ||
            limit == null || limit !in 1..maximum
        ) {
            result.error("invalid_read", "The selected document cannot be read.", null)
            return
        }

        val channel = fileChannel
        Thread {
            val reader = DocumentReader(cacheDir) { source ->
                if (source.scheme == "file") ParcelFileDescriptor.AutoCloseInputStream(sharedStorage.openReadOnly(source))
                else contentResolver.openInputStream(source)
            }
            try {
                DocumentReader.pruneInterruptedReads(cacheDir)
                val value: Any = if (stage) {
                    reader.stage(uri, limit, if (pdf) "porta-pdf-" else "porta-image-")
                } else {
                    reader.readPrefix(uri, limit)
                }
                runOnUiThread {
                    if (channel != null && fileChannel === channel) {
                        result.success(if (value is File) value.absolutePath else value)
                    } else if (value is File) {
                        value.delete()
                    }
                }
            } catch (error: Exception) {
                val code = if (error is DocumentTooLarge) "too_large" else "read_failed"
                // Return stable error codes and omit provider messages and paths.
                runOnUiThread {
                    if (channel != null && fileChannel === channel) {
                        result.error(code, "The selected document could not be read.", null)
                    }
                }
            }
        }.start()
    }

    private companion object {
        private val mediaDescriptors = mutableMapOf<Int, ParcelFileDescriptor>()

        private fun closeDetachedMedia(call: MethodCall, result: MethodChannel.Result) {
            if (call.method != "closeMedia") {
                result.notImplemented()
                return
            }
            call.argument<Int>("fd")?.let { mediaDescriptors.remove(it)?.let(::closeDescriptor) }
            result.success(null)
        }

        private fun closeDescriptor(descriptor: ParcelFileDescriptor) {
            try {
                descriptor.close()
            } catch (_: java.io.IOException) {
                // The engine may already have exited.
            }
        }

        const val OPEN_DOCUMENT_REQUEST = 7412
        const val OPEN_MULTIPLE_REQUEST = 7413
        const val OPEN_TREE_REQUEST = 7414
        const val CREATE_DOCUMENT_REQUEST = 7415
    }
}
