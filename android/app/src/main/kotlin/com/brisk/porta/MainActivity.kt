package com.brisk.porta

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.FileProvider
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.PlaybackNotification
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    // The Activity itself, not the application context: opening Android's All files
    // access page is a startActivity call, which needs an Activity to start from.
    private val sharedStorage by lazy { SharedStorage(this) }
    private var fileChannel: MethodChannel? = null
    private var pendingSelection: MethodChannel.Result? = null
    private var pendingNotificationResult: MethodChannel.Result? = null
    private var pendingCreateContents: String? = null
    private var sharedUri: Uri? = null
    private var volumeCallback: StorageManager.StorageVolumeCallback? = null
    private var videoSupport: VideoSupport? = null
    private var imageSupport: ImageSupport? = null
    private var havenKeys: HavenKeys? = null
    private var updateSupport: UpdateSupport? = null
    private var clipSupport: ClipSupport? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Draw into the display cutout of a phone held sideways instead of
        // leaving a black bar beside it; the screens keep their content clear
        // of the cutout with the insets Flutter reports.
        if (Build.VERSION.SDK_INT >= 28) {
            val attributes = window.attributes
            attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = attributes
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        acceptSharedIntent(intent)
        val appContext = applicationContext
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "porta/file_picker")
        fileChannel = channel
        Companion.setActiveChannel(channel)
        videoSupport = VideoSupport(this, flutterEngine.dartExecutor.binaryMessenger, sharedStorage)
        imageSupport = ImageSupport(this, flutterEngine.dartExecutor.binaryMessenger, sharedStorage)
        havenKeys = HavenKeys(this, flutterEngine.dartExecutor.binaryMessenger)
        updateSupport = UpdateSupport(this, flutterEngine.dartExecutor.binaryMessenger)
        clipSupport = ClipSupport(this, flutterEngine.dartExecutor.binaryMessenger)
        SoundState.register(appContext, flutterEngine.dartExecutor.binaryMessenger)
        if (Build.VERSION.SDK_INT >= 30 && volumeCallback == null) {
            val callback = object : StorageManager.StorageVolumeCallback() {
                override fun onStateChanged(volume: StorageVolume) {
                    fileChannel?.invokeMethod("storageVolumesChanged", null)
                }
            }
            getSystemService(StorageManager::class.java).registerStorageVolumeCallback(mainExecutor, callback)
            volumeCallback = callback
        }
        channel.setMethodCallHandler { call, result ->
            handleMethodCall(appContext, channel, call, result)
        }
        // The Flutter side can outlive a window (music keeps it running), and
        // then does not ask again by itself for the file this one was given.
        if (sharedUri != null) channel.invokeMethod("sharedFileAvailable", null)
    }

    private fun handleMethodCall(
        appContext: Context,
        channel: MethodChannel,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "sharedStorageSettings" -> sharedStorage.handle(call, result)
            "pickFile" -> openDocument(result, call.argument<Boolean>("downloads") == true)
            "pickFiles" -> openDocument(result, downloads = false, multiple = true)
            "requestNotificationPermission" -> requestNotificationPermission(result)
            "createTextFile" -> openCreateDocument(
                result,
                suggestedName = call.argument<String>("suggestedName") ?: "playlist.m3u8",
                mimeType = call.argument<String>("mimeType") ?: "audio/x-mpegurl",
                contents = call.argument<String>("contents") ?: "",
            )
            "pickFolder" -> openTree(result, call.argument<String>("volume"))
            "shareFiles" -> shareFiles(call, result)
            "shareText" -> shareText(call, result)
            "openWith" -> openWith(call, result)
            "printFile" -> printFile(call, result)
            "composePdf", "printPlan", "renderPdfPages" -> printSupport().handle(call, result)
            "takeSharedFile" -> takeSharedFile(result, channel)
            else -> Companion.handleEngineCall(appContext, sharedStorage, channel, call, result)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The audio service can retain the Flutter engine after this Activity leaves.
        // Keep shared URI selections, media descriptors and non-UI channel calls live.
        if (Build.VERSION.SDK_INT >= 30) {
            volumeCallback?.let { getSystemService(StorageManager::class.java).unregisterStorageVolumeCallback(it) }
            volumeCallback = null
        }
        val channel = fileChannel
        val appContext = applicationContext
        val detachedStorage = SharedStorage(appContext)
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "sharedStorageSettings", "pickFile", "pickFiles",
                "createTextFile", "pickFolder", "shareFiles", "shareText", "openWith", "printFile", "composePdf", "printPlan", "renderPdfPages" ->
                    result.error("activity_unavailable", "PORTA is currently in the background.", null)
                "takeSharedFile" -> result.success(null)
                else -> Companion.handleEngineCall(appContext, detachedStorage, channel, call, result)
            }
        }
        fileChannel = null
        videoSupport?.dispose()
        videoSupport = null
        imageSupport?.dispose()
        imageSupport = null
        havenKeys?.dispose()
        havenKeys = null
        updateSupport?.dispose()
        updateSupport = null
        clipSupport?.dispose()
        clipSupport = null
        pendingSelection = null
        pendingNotificationResult = null
        pendingCreateContents = null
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
        // Brought back from the list of recent apps, it repeats an old request
        // whose permission is gone.
        val repeated = (intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (!repeated && intent?.action == Intent.ACTION_VIEW && uri?.scheme == "content") {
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

    /** Offers plain text to other apps, with the chooser. */
    private fun shareText(call: MethodCall, result: MethodChannel.Result) {
        val text = call.argument<String>("text")
        if (text.isNullOrBlank()) {
            result.success(false)
            return
        }
        try {
            val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
            startActivity(Intent.createChooser(intent, null))
            result.success(true)
        } catch (error: ActivityNotFoundException) {
            result.success(false)
        }
    }

    /** Offers a file to other apps that can play or show it, with the chooser. */
    private fun openWith(call: MethodCall, result: MethodChannel.Result) {
        val text = call.argument<String>("uri")
        val hint = call.argument<String>("mimeType")
        if (text.isNullOrEmpty()) {
            result.success(false)
            return
        }
        try {
            val uri = Uri.parse(text)
            val target = when (uri.scheme) {
                "content" -> uri
                "file" -> shareLocalFile(uri)
                else -> throw IllegalArgumentException("Unsupported reference")
            }
            val type = hint ?: contentResolver.getType(target) ?: "audio/*"
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(target, type)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            intent.clipData = ClipData.newUri(contentResolver, "PORTA", target)
            val chooser = Intent.createChooser(intent, null)
            // PORTA is also a viewer for audio; leave it out of its own list.
            chooser.putExtra(
                Intent.EXTRA_EXCLUDE_COMPONENTS,
                arrayOf(android.content.ComponentName(this, MainActivity::class.java)),
            )
            startActivity(chooser)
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

    private fun printSupport() = PrintSupport(this, contentResolver) { uri ->
        when (uri.scheme) {
            "content" -> uri
            "file" -> shareLocalFile(uri)
            else -> throw IllegalArgumentException("Unsupported reference")
        }
    }

    /** Hands a PDF, picture or text file to Android's print dialog. The file is only read. */
    private fun printFile(call: MethodCall, result: MethodChannel.Result) {
        val text = call.argument<String>("uri")
        val kind = call.argument<String>("kind")
        val name = call.argument<String>("name")
        if (text.isNullOrEmpty() || kind.isNullOrEmpty()) {
            result.success(false)
            return
        }
        try {
            val uri = Uri.parse(text)
            val target = when (uri.scheme) {
                "content" -> uri
                "file" -> shareLocalFile(uri)
                else -> throw IllegalArgumentException("Unsupported print reference")
            }
            result.success(printSupport().print(target, kind, name ?: "Document"))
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
            Companion.storageVolumes(applicationContext).mapNotNull { it.directory?.canonicalFile }
        } else {
            @Suppress("DEPRECATION")
            listOf(Environment.getExternalStorageDirectory().canonicalFile)
        }
        require(file.isFile && file.canRead() && roots.any {
            file.canonicalPath == it.canonicalPath ||
                file.canonicalPath.startsWith(it.canonicalPath + File.separator)
        })
        return FileProvider.getUriForFile(this, "$packageName.shares", file)
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        if (pendingNotificationResult != null) {
            result.error("permission_request_busy", "A notification permission request is already active.", null)
            return
        }
        pendingNotificationResult = result
        try {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_NOTIFICATIONS,
            )
        } catch (_: Exception) {
            pendingNotificationResult = null
            result.error("permission_request_failed", "Notification permission could not be requested.", null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_NOTIFICATIONS) return
        val result = pendingNotificationResult ?: return
        pendingNotificationResult = null
        result.success(
            grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED,
        )
    }

    private fun takeSharedFile(result: MethodChannel.Result, channel: MethodChannel) {
        val uri = sharedUri
        if (uri == null) {
            result.success(null)
            return
        }
        sharedUri = null
        Companion.describeSelection(applicationContext, channel, uri, result, temporary = true)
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

    private fun openTree(result: MethodChannel.Result, volume: String?) {
        val storage = volume?.let { id ->
            Companion.storageVolumes(applicationContext).firstOrNull { Companion.volumeId(it) == id }
        }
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
        if (havenKeys?.activityResult(requestCode, resultCode) == true) return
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
            val contentUris = uris.filter { it.scheme == "content" }
            Companion.replaceBatch(contentUris)
            val channel = fileChannel
            val appContext = applicationContext
            Thread {
                val details = contentUris.map { Companion.documentDetails(appContext, it) }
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
                val appContext = applicationContext
                Thread {
                    val entry = runCatching { Companion.rootEntry(appContext, uri) }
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
        val channel = fileChannel ?: return
        Companion.describeSelection(
            applicationContext,
            channel,
            uri,
            result,
            temporary = false,
            consumePending = {
                if (channel === fileChannel && pendingSelection === result) {
                    pendingSelection = null
                    true
                } else false
            },
        )
    }

    private companion object {
        private const val REQUEST_NOTIFICATIONS = 9001
        private const val MAX_ACTIVE_SELECTIONS = 128
        private val mainHandler = Handler(Looper.getMainLooper())
        private val stateLock = Any()
        private val activeSelections = LinkedHashMap<String, Int>(16, 0.75f, true)
        private val batchUris = mutableSetOf<Uri>()
        private val mediaDescriptors = mutableMapOf<Int, ParcelFileDescriptor>()
        private var activeChannel: MethodChannel? = null

        private fun setActiveChannel(channel: MethodChannel) {
            synchronized(stateLock) {
                activeChannel = channel
            }
        }

        private fun isChannelActive(channel: MethodChannel): Boolean =
            synchronized(stateLock) { activeChannel === channel }

        private fun retainSelectionUri(uri: Uri) {
            val key = uri.toString()
            synchronized(stateLock) {
                val count = activeSelections[key]
                if (count == null && activeSelections.size >= MAX_ACTIVE_SELECTIONS) {
                    val oldest = activeSelections.keys.firstOrNull()
                    if (oldest != null) activeSelections.remove(oldest)
                }
                activeSelections[key] = (count ?: 0) + 1
            }
        }

        private fun releaseSelectionUri(rawUri: String?) {
            if (rawUri == null) return
            synchronized(stateLock) {
                val count = activeSelections[rawUri] ?: return
                if (count <= 1) activeSelections.remove(rawUri)
                else activeSelections[rawUri] = count - 1
            }
        }

        private fun isSelectionActive(uri: Uri): Boolean =
            synchronized(stateLock) { activeSelections.containsKey(uri.toString()) }

        private fun replaceBatch(uris: List<Uri>) {
            synchronized(stateLock) {
                batchUris.clear()
                batchUris.addAll(uris)
            }
        }

        private fun clearBatch() {
            synchronized(stateLock) { batchUris.clear() }
        }

        private fun isInBatch(uri: Uri): Boolean =
            synchronized(stateLock) { uri in batchUris }

        private fun handleEngineCall(
            context: Context,
            storage: SharedStorage,
            channel: MethodChannel,
            call: MethodCall,
            result: MethodChannel.Result,
        ) {
            when (call.method) {
                "closePlaybackNotification" -> {
                    PlaybackNotification.close()
                    result.success(null)
                }
                "deviceIndexStatus", "deviceIndexPage", "deviceIndexStart",
                "deviceIndexCancel", "deviceIndexClear", "deviceIndexHidden", "deviceIndexExclude",
                "deviceIndexForget", "deviceIndexAppMedia", "deviceIndexSummary",
                "deviceIndexSameSize", "deviceIndexFolders" ->
                    DeviceIndex.get(context).handle(call, result)
                "sharedStorageStatus", "sharedStorageRoots",
                "sharedStorageDownloads", "sharedStorageFolder" -> storage.handle(call, result)
                "revokeTree" -> revokeTree(context, call.argument<String>("uri"), result)
                "storageVolumes" -> result.success(storageVolumes(context).map { volume ->
                    mapOf(
                        "id" to volumeId(volume),
                        "name" to volume.getDescription(context),
                        "primary" to volume.isPrimary,
                        "removable" to volume.isRemovable,
                    )
                })
                "listRoots", "listFolder" -> browseStorage(context, channel, call, result)
                "closeBatch" -> {
                    clearBatch()
                    result.success(null)
                }
                "reopenFile" -> reopenFile(context, storage, channel, call, result)
                "retainFile" -> retainFile(context, call, result)
                "pruneGrants" -> {
                    val keep = call.argument<List<String>>("keep")
                    if (keep == null || !pruneGrants(context, keep.toSet())) {
                        result.error("grant_cleanup_failed", "Saved file access could not be removed.", null)
                    } else {
                        result.success(null)
                    }
                }
                "readPrefix", "stageFile", "stagePdf" -> readDocument(context, storage, channel, call, result)
                "openMedia" -> openMedia(context, storage, channel, call, result)
                "releaseSelection" -> {
                    releaseSelectionUri(call.argument<String>("uri"))
                    result.success(null)
                }
                "closeMedia" -> {
                    val fd = call.argument<Int>("fd")
                    if (fd != null) {
                        val descriptor = synchronized(stateLock) { mediaDescriptors.remove(fd) }
                        descriptor?.let(::closeDescriptor)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        private fun storageVolumes(context: Context): List<StorageVolume> =
            context.getSystemService(StorageManager::class.java).storageVolumes.filter {
                it.state == Environment.MEDIA_MOUNTED || it.state == Environment.MEDIA_MOUNTED_READ_ONLY
            }

        private fun volumeId(volume: StorageVolume): String? =
            if (volume.isPrimary) "primary" else volume.uuid

        private fun treeGrants(contentResolver: ContentResolver): List<Uri> =
            contentResolver.persistedUriPermissions
                .filter { it.isReadPermission && DocumentsContract.isTreeUri(it.uri) }
                .map { it.uri }

        private fun hasTreeAccess(contentResolver: ContentResolver, uri: Uri): Boolean {
            if (!DocumentsContract.isTreeUri(uri)) return false
            return treeGrants(contentResolver).any { root ->
                root.authority == uri.authority &&
                    DocumentsContract.getTreeDocumentId(root) == DocumentsContract.getTreeDocumentId(uri)
            }
        }

        private fun revokeTree(context: Context, rawUri: String?, result: MethodChannel.Result) {
            val uri = rawUri?.let(Uri::parse)
            if (uri == null || uri.scheme != "content" || !DocumentsContract.isTreeUri(uri)) {
                result.success(false)
                return
            }
            val revoked = try {
                context.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                true
            } catch (_: SecurityException) {
                false
            }
            result.success(revoked)
        }

        private fun rootEntry(context: Context, root: Uri): Map<String, Any?> {
            val id = DocumentsContract.getTreeDocumentId(root)
            val uri = DocumentsContract.buildDocumentUriUsingTree(root, id)
            val details = documentDetails(context, uri)
            return details + mapOf(
                "directory" to true,
                "treeId" to id,
                "name" to ((details["name"] as? String)?.takeUnless { it == "Unnamed file" }
                    ?: id.substringAfterLast('/').substringAfterLast(':').ifBlank { "Shared folder" }),
            )
        }

        private fun browseStorage(
            context: Context,
            channel: MethodChannel,
            call: MethodCall,
            result: MethodChannel.Result,
        ) {
            val resolver = context.contentResolver
            Thread {
                val entries = runCatching {
                    if (call.method == "listRoots") {
                        treeGrants(resolver).map { rootEntry(context, it) }
                    } else {
                        val uri = call.argument<String>("uri")?.let(Uri::parse) ?: throw SecurityException()
                        if (uri.scheme != "content" || !hasTreeAccess(resolver, uri)) throw SecurityException()
                        listFolder(resolver, uri)
                    }
                }
                mainHandler.post {
                    if (isChannelActive(channel)) {
                        entries.fold(
                            onSuccess = { result.success(it) },
                            onFailure = { result.error("folder_unavailable", "This folder could not be read.", null) },
                        )
                    }
                }
            }.start()
        }

        private fun listFolder(contentResolver: ContentResolver, uri: Uri): List<Map<String, Any?>> {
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

        private fun reopenFile(
            context: Context,
            storage: SharedStorage,
            channel: MethodChannel,
            call: MethodCall,
            result: MethodChannel.Result,
        ) {
            val requested = call.argument<String>("uri")?.let(Uri::parse)
            if (requested?.scheme == "file") {
                Thread {
                    val details = runCatching { storage.describe(requested) }.getOrNull()
                    mainHandler.post {
                        if (isChannelActive(channel)) {
                            if (details != null) {
                                retainSelectionUri(Uri.parse(details["uri"] as String))
                            }
                            result.success(details)
                        }
                    }
                }.start()
                return
            }
            val resolver = context.contentResolver
            val uri = requested?.takeIf {
                it.scheme == "content" && (
                    isInBatch(it) || hasTreeAccess(resolver, it) ||
                    resolver.persistedUriPermissions.any { grant ->
                        grant.isReadPermission && grant.uri == it
                    }
                )
            }
            if (uri == null) {
                result.success(null)
                return
            }
            describeSelection(context, channel, uri, result)
        }

        private fun retainFile(context: Context, call: MethodCall, result: MethodChannel.Result) {
            val uri = call.argument<String>("uri")?.let(Uri::parse)
            if (uri == null || uri.scheme != "content") {
                result.success(false)
                return
            }
            val resolver = context.contentResolver
            if (hasTreeAccess(resolver, uri)) {
                result.success(true)
                return
            }
            if (!isSelectionActive(uri) && !isInBatch(uri) &&
                resolver.persistedUriPermissions.none { it.isReadPermission && it.uri == uri }
            ) {
                result.success(false)
                return
            }
            val retained = try {
                resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                true
            } catch (_: SecurityException) {
                false
            }
            result.success(retained)
        }

        private fun pruneGrants(context: Context, keep: Set<String>): Boolean {
            val resolver = context.contentResolver
            return try {
                val obsolete = resolver.persistedUriPermissions
                    .filter { it.isReadPermission && !DocumentsContract.isTreeUri(it.uri) && it.uri.toString() !in keep }
                for (permission in obsolete) {
                    try {
                        resolver.releasePersistableUriPermission(
                            permission.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION,
                        )
                    } catch (_: SecurityException) {
                        // The provider may have already revoked this grant.
                    }
                }
                resolver.persistedUriPermissions.none {
                    it.isReadPermission && !DocumentsContract.isTreeUri(it.uri) && it.uri.toString() !in keep
                }
            } catch (_: SecurityException) {
                false
            }
        }

        private fun describeSelection(
            context: Context,
            channel: MethodChannel,
            uri: Uri,
            result: MethodChannel.Result,
            temporary: Boolean = false,
            consumePending: (() -> Boolean)? = null,
        ) {
            Thread {
                val details = documentDetails(context, uri, temporary)
                mainHandler.post {
                    if (isChannelActive(channel) && (consumePending == null || consumePending())) {
                        retainSelectionUri(uri)
                        result.success(details)
                    }
                }
            }.start()
        }

        private fun documentDetails(
            context: Context,
            uri: Uri,
            temporary: Boolean = false,
        ): Map<String, Any?> = try {
            val resolver = context.contentResolver
            val fields = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
            var name: String? = null
            var size: Long? = null
            resolver.query(uri, fields, null, null, null)?.use { cursor ->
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
                "mimeType" to resolver.getType(uri),
                "uri" to uri.toString(),
                "temporary" to temporary,
            )
        } catch (_: Exception) {
            mapOf("uri" to uri.toString(), "temporary" to temporary)
        }

        private fun openMedia(
            context: Context,
            storage: SharedStorage,
            channel: MethodChannel,
            call: MethodCall,
            result: MethodChannel.Result,
        ) {
            val requested = call.argument<String>("uri")?.let(Uri::parse)
            if (requested == null || !isChannelActive(channel) || !isSelectionActive(requested)) {
                result.error("invalid_read", "The selected media cannot be opened.", null)
                return
            }

            val resolver = context.contentResolver
            Thread {
                val descriptor = try {
                    if (requested.scheme == "file") storage.openReadOnly(requested)
                    else resolver.openFileDescriptor(requested, "r")
                } catch (_: Exception) {
                    null
                }
                mainHandler.post {
                    if (!isChannelActive(channel)) {
                        descriptor?.let(::closeDescriptor)
                    } else if (descriptor == null || !isSelectionActive(requested)) {
                        descriptor?.let(::closeDescriptor)
                        result.error("read_failed", "The selected media could not be opened.", null)
                    } else {
                        synchronized(stateLock) {
                            mediaDescriptors[descriptor.fd] = descriptor
                        }
                        result.success(descriptor.fd)
                    }
                }
            }.start()
        }

        private fun readDocument(
            context: Context,
            storage: SharedStorage,
            channel: MethodChannel,
            call: MethodCall,
            result: MethodChannel.Result,
        ) {
            val uri = call.argument<String>("uri")?.let(Uri::parse)
            val limit = call.argument<Int>("limit")
            val pdf = call.method == "stagePdf"
            val stage = pdf || call.method == "stageFile"
            val maximum = when {
                pdf -> 256 * 1024 * 1024
                stage -> 24 * 1024 * 1024
                else -> PREFIX_LIMIT
            }
            if (uri == null || !isSelectionActive(uri) ||
                limit == null || limit !in 1..maximum
            ) {
                result.error("invalid_read", "The selected document cannot be read.", null)
                return
            }

            val cache = context.cacheDir
            val resolver = context.contentResolver
            Thread {
                val reader = DocumentReader(cache) { source ->
                    if (source.scheme == "file") ParcelFileDescriptor.AutoCloseInputStream(storage.openReadOnly(source))
                    else resolver.openInputStream(source)
                }
                try {
                    DocumentReader.pruneInterruptedReads(cache)
                    val value: Any = if (stage) {
                        reader.stage(uri, limit, if (pdf) "porta-pdf-" else "porta-image-")
                    } else {
                        reader.readPrefix(uri, limit)
                    }
                    mainHandler.post {
                        if (isChannelActive(channel)) {
                            result.success(if (value is File) value.absolutePath else value)
                        } else if (value is File) {
                            value.delete()
                        }
                    }
                } catch (error: Exception) {
                    val code = if (error is DocumentTooLarge) "too_large" else "read_failed"
                    // Return stable error codes and omit provider messages and paths.
                    mainHandler.post {
                        if (isChannelActive(channel)) {
                            result.error(code, "The selected document could not be read.", null)
                        }
                    }
                }
            }.start()
        }

        private fun closeDescriptor(descriptor: ParcelFileDescriptor) {
            try {
                descriptor.close()
            } catch (_: java.io.IOException) {
                // The engine may already have exited.
            }
        }

        // The most a prefix read may ask for: the details screen of a file with
        // no viewer shows its first 256 KB. test/android_read_limit_test.dart
        // holds the Dart side to this number.
        const val PREFIX_LIMIT = 512 * 1024

        const val OPEN_DOCUMENT_REQUEST = 7412
        const val OPEN_MULTIPLE_REQUEST = 7413
        const val OPEN_TREE_REQUEST = 7414
        const val CREATE_DOCUMENT_REQUEST = 7415
    }
}
