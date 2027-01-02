package com.brisk.porta

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.file.DirectoryIteratorException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.attribute.BasicFileAttributes
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Private, rebuildable metadata. Saved files and their URI grants live elsewhere. */
internal class DeviceIndex private constructor(context: Context) {
    private val storage = SharedStorage(context)
    private val store = Store(context).apply { setWriteAheadLoggingEnabled(true) }
    private val reader = Executors.newSingleThreadExecutor()
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val running = AtomicBoolean()
    private val stopping = AtomicBoolean()
    @Volatile private var scanFailed = false
    @Volatile private var excludedPaths: Set<String> = emptySet()

    private class Store(context: Context) : SQLiteOpenHelper(context, File(context.noBackupFilesDir, "device-index.db").absolutePath, null, 1) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
            db.execSQL("""CREATE TABLE files (
                path TEXT PRIMARY KEY, volume TEXT NOT NULL, parent TEXT NOT NULL,
                name TEXT NOT NULL, folded TEXT NOT NULL, kind TEXT NOT NULL,
                extension TEXT NOT NULL, bytes INTEGER NOT NULL, modified INTEGER NOT NULL,
                generation TEXT NOT NULL
            )""")
            db.execSQL("CREATE INDEX files_name ON files(folded, path)")
            db.execSQL("CREATE INDEX files_kind_name ON files(kind, folded, path)")
            db.execSQL("CREATE INDEX files_volume_name ON files(volume, folded, path)")
            db.execSQL("CREATE TABLE pending (path TEXT PRIMARY KEY, volume TEXT NOT NULL)")
        }

        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "deviceIndexStart" -> {
                start(call.argument<Boolean>("refresh") == true, call.argument<Boolean>("resume") == true)
                result.success(null)
            }
            "deviceIndexCancel" -> {
                stopping.set(true)
                respond(worker, result) {
                    put(store.writableDatabase, "paused", "true")
                    null
                }
            }
            "deviceIndexClear", "deviceIndexHidden", "deviceIndexAppMedia" -> {
                stopping.set(true)
                respond(worker, result) {
                    val db = store.writableDatabase
                    transaction(db) {
                        db.delete("files", null, null)
                        db.delete("pending", null, null)
                        db.delete("meta", "key NOT IN (?, ?)", arrayOf("hidden", "excluded"))
                        if (call.method == "deviceIndexHidden") {
                            put(db, "hidden", (call.argument<Boolean>("include") == true).toString())
                        }
                        if (call.method == "deviceIndexAppMedia") {
                            storage.appMedia = call.argument<Boolean>("include") == true
                        }
                        put(db, "paused", (call.method == "deviceIndexClear").toString())
                    }
                    scanFailed = false
                    if (call.method != "deviceIndexClear") start(true)
                    null
                }
            }
            "deviceIndexForget" -> {
                // Files PORTA itself renamed, moved or deleted leave the index at
                // once, instead of waiting for the next scan to notice.
                val paths = call.argument<List<String>>("paths").orEmpty().take(1000)
                respond(worker, result) {
                    val db = store.writableDatabase
                    transaction(db) {
                        for (path in paths) {
                            db.delete("files", "path = ?", arrayOf(path))
                            db.delete("pending", "path = ?", arrayOf(path))
                        }
                    }
                    null
                }
            }
            "deviceIndexExclude" -> {
                val folder = call.argument<String>("path")?.trim()?.trimEnd('/')
                val exclude = call.argument<Boolean>("exclude") == true
                respond(worker, result) {
                    val db = store.writableDatabase
                    if (folder.isNullOrEmpty() || !folder.startsWith("/")) return@respond null
                    val current = excludedFolders(db).toMutableSet()
                    if (exclude) {
                        current.add(folder)
                        val like = likeEscape(folder) + "/%"
                        transaction(db) {
                            put(db, "excluded", current.sorted().joinToString(NEWLINE))
                            db.delete("files", "parent = ? OR parent LIKE ? ESCAPE '!'", arrayOf(folder, like))
                            db.delete("pending", "path = ? OR path LIKE ? ESCAPE '!'", arrayOf(folder, like))
                        }
                        excludedPaths = current
                    } else {
                        current.remove(folder)
                        put(db, "excluded", current.sorted().joinToString(NEWLINE))
                        excludedPaths = current
                        // Files in a folder that is included again are found by a refresh.
                        start(true)
                    }
                    null
                }
            }
            else -> respond(reader, result) {
                when (call.method) {
                    "deviceIndexStatus" -> status()
                    "deviceIndexSummary" -> summary()
                    "deviceIndexSameSize" -> sameSize()
                    "deviceIndexFolders" -> folders()
                    else -> page(call)
                }
            }
        }
    }

    private fun respond(executor: java.util.concurrent.Executor, result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            try {
                val data = block()
                main.post { result.success(data) }
            } catch (_: Exception) {
                main.post { result.error("index_unavailable", "The local library index is unavailable.", null) }
            }
        }
    }

    @Synchronized
    private fun start(refresh: Boolean, resume: Boolean = false) {
        if (!storage.granted() || !running.compareAndSet(false, true)) return
        stopping.set(false)
        scanFailed = false
        worker.execute {
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            try {
                scan(refresh, resume)
            } catch (_: InterruptedScan) {
                // The remaining on-disk queue allows the scan to be resumed.
            } catch (_: Exception) {
                scanFailed = true
            } finally {
                running.set(false)
            }
        }
    }

    private fun volumeKey(volumes: List<SharedStorage.Volume>) =
        volumes.map { it.root.toString() }.sorted().joinToString("\n")

    private fun scan(refresh: Boolean, resume: Boolean) {
        val db = store.writableDatabase
        excludedPaths = excludedFolders(db)
        if (!refresh && !resume && get(db, "paused") == "true") return
        if (resume) put(db, "paused", "false")
        val volumes = storage.mountedVolumes()
        if (volumes.isEmpty()) return
        val key = volumeKey(volumes)
        val sameVolumes = get(db, "volumes") == key
        var generation = get(db, "generation")
        val unfinished = get(db, "unfinished") == "true"
        if (!refresh && sameVolumes && !unfinished && get(db, "last") != null) return
        if (refresh || !sameVolumes || generation == null || !unfinished) {
            val nextGeneration = System.currentTimeMillis().toString()
            generation = nextGeneration
            transaction(db) {
                put(db, "generation", nextGeneration)
                put(db, "volumes", key)
                put(db, "unfinished", "true")
                put(db, "skipped", "0")
                db.delete("pending", null, null)
                for (volume in volumes) {
                    enqueue(db, volume.root, volume.root.toString())
                    // The walk from the root never enters Android, so this is queued by itself.
                    val others = storage.appMediaFolder(volume.root)
                    if (storage.appMedia && Files.isDirectory(others, NOFOLLOW_LINKS)) {
                        enqueue(db, others, volume.root.toString())
                    }
                }
            }
        }
        val scanGeneration = checkNotNull(generation)
        put(db, "paused", "false")
        val hidden = get(db, "hidden") == "true"
        var skipped = get(db, "skipped")?.toIntOrNull() ?: 0
        var visited = 0
        while (true) {
            checkRunning()
            if (visited++ % 24 == 0 && volumeKey(storage.mountedVolumes()) != key) throw InterruptedScan()
            val next = db.rawQuery("SELECT path,volume FROM pending ORDER BY rowid LIMIT 1", null).use {
                if (it.moveToFirst()) it.getString(0) to it.getString(1) else null
            } ?: break
            val (path, _) = next
            if (isExcluded(path)) {
                db.delete("pending", "path=?", arrayOf(path))
                continue
            }
            try {
                val uri = Uri.fromFile(java.io.File(path))
                val (folder, root) = storage.resolve(uri.toString(), volumes, appMediaToo = true)
                scanFolder(db, folder, root, scanGeneration, hidden)
            } catch (_: IOException) {
                skipped++
            } catch (_: SecurityException) {
                skipped++
            } catch (_: DirectoryIteratorException) {
                skipped++
            }
            checkRunning()
            transaction(db) {
                db.delete("pending", "path=?", arrayOf(path))
                put(db, "skipped", skipped.toString())
            }
        }
        checkRunning()
        if (volumeKey(storage.mountedVolumes()) != key) throw InterruptedScan()
        transaction(db) {
            db.delete("files", "generation != ?", arrayOf(scanGeneration))
            put(db, "last", System.currentTimeMillis().toString())
            put(db, "unfinished", "false")
        }
    }

    private fun scanFolder(db: SQLiteDatabase, folder: Path, volume: SharedStorage.Volume, generation: String, hidden: Boolean) {
        Files.newDirectoryStream(folder).use { children ->
            val iterator = children.iterator()
            while (iterator.hasNext()) {
                checkRunning()
                val files = ArrayList<ContentValues>(BATCH_SIZE)
                val folders = ArrayList<Path>()
                var scanned = 0
                while (scanned++ < BATCH_SIZE && iterator.hasNext()) {
                    val child = iterator.next()
                    val name = child.fileName.toString()
                    // Files waiting in PORTA's bin are deleted as far as lists go.
                    if (name == BIN_FOLDER || (!hidden && name.startsWith('.'))) continue
                    val appMedia = storage.inAppMedia(child, volume.root)
                    if (!appMedia && !storage.inScope(child, volume.root)) continue
                    val attributes = try {
                        Files.readAttributes(child, BasicFileAttributes::class.java, NOFOLLOW_LINKS)
                    } catch (_: IOException) {
                        continue
                    } catch (_: SecurityException) {
                        continue
                    }
                    if (attributes.isDirectory) {
                        if (!isExcluded(child.toString())) folders.add(child)
                    } else if (attributes.isRegularFile && Files.isReadable(child) && (!appMedia || isMedia(name))) {
                        val extension = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
                        files.add(ContentValues().apply {
                            put("path", child.toString())
                            put("volume", volume.root.toString())
                            put("parent", folder.toString())
                            put("name", name)
                            put("folded", fold(name))
                            put("extension", extension)
                            put("kind", category(extension))
                            put("bytes", attributes.size())
                            put("modified", attributes.lastModifiedTime().toMillis())
                            put("generation", generation)
                        })
                    }
                }
                checkRunning()
                transaction(db) {
                    for (child in folders) enqueue(db, child, volume.root.toString())
                    for (file in files) db.insertWithOnConflict("files", null, file, SQLiteDatabase.CONFLICT_REPLACE)
                }
            }
        }
    }

    private fun status(): Map<String, Any?> {
        val access = storage.accessStatus()
        if (access != "granted") return mapOf("access" to access)
        val volumes = storage.mountedVolumes()
        val db = store.readableDatabase
        val ids = volumes.map { it.root.toString() }
        val counts = mutableMapOf<String, Int>()
        if (ids.isNotEmpty()) {
            val placeholders = ids.joinToString(",") { "?" }
            val generation = activeGeneration(db)
            val where = if (generation == null) "" else " AND generation = ?"
            val args = if (generation == null) ids else ids + generation
            db.rawQuery("SELECT kind,count(*) FROM files WHERE volume IN ($placeholders)$where GROUP BY kind", args.toTypedArray()).use {
                while (it.moveToNext()) counts[it.getString(0)] = it.getInt(1)
            }
        }
        val last = get(db, "last")?.toLongOrNull()
        val downloadsUri = if (storage.granted()) {
            storage.downloadsDirectory(volumes)?.let { Uri.fromFile(it.toFile()).toString() }
        } else {
            null
        }
        return mapOf(
            "access" to access,
            "running" to running.get(),
            "failed" to scanFailed,
            "paused" to (get(db, "paused") == "true"),
            "incomplete" to (get(db, "unfinished") == "true" || get(db, "volumes") != volumeKey(volumes)),
            "skipped" to (get(db, "skipped")?.toIntOrNull() ?: 0),
            "last" to last,
            "counts" to counts,
            "volumes" to volumes.map {
                mapOf(
                    "id" to it.root.toString(),
                    "volumeId" to it.id,
                    "name" to it.name,
                    "rootUri" to Uri.fromFile(it.root.toFile()).toString(),
                    "primary" to it.primary,
                    "removable" to it.removable,
                    "readOnly" to it.readOnly,
                    "downloadsUri" to if (it.primary) downloadsUri else null,
                )
            },
            "mountedVolumes" to storage.describedVolumes(),
            "hidden" to (get(db, "hidden") == "true"),
            "appMedia" to storage.appMedia,
            "excluded" to excludedFolders(db).sorted(),
        )
    }

    /** Room on each mounted volume, and what the indexed files of each kind take. */
    private fun summary(): Map<String, Any?> {
        if (!storage.granted()) return emptyMap()
        val volumes = storage.mountedVolumes()
        val bytes = mutableMapOf<String, Long>()
        val onVolume = mutableMapOf<String, MutableMap<String, Long>>()
        if (volumes.isNotEmpty()) {
            val db = store.readableDatabase
            val ids = volumes.map { it.root.toString() }
            val generation = activeGeneration(db)
            val where = if (generation == null) "" else " AND generation = ?"
            val args = if (generation == null) ids else ids + generation
            db.rawQuery(
                "SELECT volume,kind,sum(bytes) FROM files WHERE volume IN (${ids.joinToString(",") { "?" }})$where GROUP BY volume,kind",
                args.toTypedArray(),
            ).use {
                while (it.moveToNext()) {
                    val kind = it.getString(1)
                    onVolume.getOrPut(it.getString(0)) { mutableMapOf() }[kind] = it.getLong(2)
                    bytes[kind] = (bytes[kind] ?: 0) + it.getLong(2)
                }
            }
        }
        return mapOf(
            "bytes" to bytes,
            "volumes" to volumes.map {
                val root = it.root.toFile()
                val id = it.root.toString()
                mapOf(
                    "id" to id,
                    "name" to it.name,
                    "total" to root.totalSpace,
                    "free" to root.usableSpace,
                    "bytes" to onVolume[id].orEmpty(),
                )
            },
        )
    }

    /** The folders whose own files take the most room, biggest first. */
    private fun folders(): Map<String, Any?> {
        if (!storage.granted()) return emptyMap()
        val ids = storage.mountedVolumes().map { it.root.toString() }
        if (ids.isEmpty()) return emptyMap()
        val db = store.readableDatabase
        val generation = activeGeneration(db)
        val where = "volume IN (${ids.joinToString(",") { "?" }})" +
            if (generation == null) "" else " AND generation = ?"
        val args = if (generation == null) ids else ids + generation
        val items = ArrayList<Map<String, Any?>>()
        db.rawQuery(
            "SELECT parent,sum(bytes),count(*) FROM files WHERE $where GROUP BY parent " +
                "HAVING sum(bytes) > 0 ORDER BY sum(bytes) DESC,parent LIMIT $MAX_FOLDERS",
            args.toTypedArray(),
        ).use { rows ->
            while (rows.moveToNext()) {
                items.add(mapOf("path" to rows.getString(0), "bytes" to rows.getLong(1), "files" to rows.getInt(2)))
            }
        }
        return mapOf("items" to items)
    }

    /**
     * Files whose size at least one other file has, biggest first: the only
     * ones that can hold the same bytes. Capped, so the answer stays small.
     */
    private fun sameSize(): Map<String, Any?> {
        if (!storage.granted()) return emptyMap()
        val volumes = storage.mountedVolumes().associateBy { it.root.toString() }
        if (volumes.isEmpty()) return emptyMap()
        val db = store.readableDatabase
        val ids = volumes.keys.toList()
        val generation = activeGeneration(db)
        val where = "volume IN (${ids.joinToString(",") { "?" }}) AND bytes > 0" +
            if (generation == null) "" else " AND generation = ?"
        val args = if (generation == null) ids else ids + generation
        val entries = ArrayList<Map<String, Any?>>()
        db.rawQuery(
            "SELECT path,volume,parent,name,extension,bytes,modified,kind FROM files WHERE $where " +
                "AND bytes IN (SELECT bytes FROM files WHERE $where GROUP BY bytes HAVING count(*) > 1) " +
                "ORDER BY bytes DESC,path LIMIT ${MAX_SAME_SIZE + 1}",
            (args + args).toTypedArray(),
        ).use { rows ->
            while (rows.moveToNext()) entries.add(entry(rows, volumes))
        }
        return mapOf("items" to entries.take(MAX_SAME_SIZE), "hasMore" to (entries.size > MAX_SAME_SIZE))
    }

    /** One row of a "SELECT path,volume,parent,name,extension,bytes,modified,kind". */
    private fun entry(rows: android.database.Cursor, volumes: Map<String, SharedStorage.Volume>): Map<String, Any?> = mapOf(
        "uri" to Uri.fromFile(java.io.File(rows.getString(0))).toString(),
        "volume" to volumes[rows.getString(1)]?.name,
        "parent" to rows.getString(2),
        "name" to rows.getString(3),
        "extension" to rows.getString(4),
        "bytes" to rows.getLong(5),
        "modified" to rows.getLong(6),
        "kind" to rows.getString(7),
    )

    private fun page(call: MethodCall): Map<String, Any?> {
        val empty = mapOf("items" to emptyList<Any>(), "hasMore" to false)
        if (!storage.granted()) return empty
        val volumes = storage.mountedVolumes().associateBy { it.root.toString() }
        val filterVolume = call.argument<String>("volume")
        val ids = volumes.keys.filter { filterVolume == null || it == filterVolume }
        if (ids.isEmpty()) return empty
        val db = store.readableDatabase
        val arguments = ids.toMutableList()
        val constraints = mutableListOf("volume IN (${ids.joinToString(",") { "?" }})")
        val generation = activeGeneration(db)
        generation?.let {
            constraints.add("generation = ?")
            arguments.add(it)
        }
        val query = fold(call.argument<String>("query").orEmpty().trim().take(250))
        // Every word, wherever it is: "clip 20s" finds clip20s.mp4.
        for (word in query.split(Regex("\\s+")).filter { it.isNotEmpty() }.take(8)) {
            constraints.add("instr(folded, ?) > 0")
            arguments.add(word)
        }
        val kind = call.argument<String>("kind")
        if (!kind.isNullOrEmpty()) {
            constraints.add("kind = ?")
            arguments.add(kind)
        }
        val extension = call.argument<String>("extension").orEmpty().trim().trimStart('.').lowercase(Locale.ROOT)
        if (extension.isNotEmpty()) {
            constraints.add("extension = ?")
            arguments.add(extension.take(20))
        }
        val folder = fold(call.argument<String>("folder").orEmpty().trim().take(250))
        if (folder.isNotEmpty()) {
            constraints.add("instr(lower(parent), ?) > 0")
            arguments.add(folder)
        }
        // Only the files right in this folder.
        val parent = call.argument<String>("parent")
        if (!parent.isNullOrEmpty()) {
            constraints.add("parent = ?")
            arguments.add(parent)
        }
        val order = when (call.argument<String>("order")) {
            "date" -> "modified DESC,folded,path"
            "size" -> "bytes DESC,folded,path"
            "oldest" -> "modified ASC,folded,path"
            "smallest" -> "bytes ASC,folded,path"
            "type" -> "extension,folded,path"
            else -> if (query.isEmpty()) "folded,path" else {
                // The name asked for comes first, then names that begin with it.
                repeat(5) { arguments.add(query) }
                "CASE WHEN folded = ? OR (instr(folded, ? || '.') = 1 AND instr(substr(folded, length(?) + 2), '.') = 0) THEN 0 " +
                    "WHEN instr(folded, ?) = 1 THEN 1 WHEN instr(folded, ?) > 0 THEN 2 ELSE 3 END,folded,path"
            }
        }
        val limit = (call.argument<Int>("limit") ?: PAGE_SIZE).coerceIn(1, MAX_PAGE_SIZE)
        arguments.add((limit + 1).toString())
        arguments.add((call.argument<Int>("offset") ?: 0).coerceAtLeast(0).toString())
        val entries = ArrayList<Map<String, Any?>>()
        db.rawQuery(
            "SELECT path,volume,parent,name,extension,bytes,modified,kind FROM files WHERE ${constraints.joinToString(" AND ")} ORDER BY $order LIMIT ? OFFSET ?",
            arguments.toTypedArray(),
        ).use { rows ->
            while (rows.moveToNext()) entries.add(entry(rows, volumes))
        }
        if (!storage.granted()) return empty
        return mapOf(
            "items" to entries.take(limit),
            "hasMore" to (entries.size > limit),
            "pageSize" to limit,
            // Only what the unfinished scan has reached so far.
            "partial" to (generation != null),
        )
    }

    private fun activeGeneration(db: SQLiteDatabase): String? =
        if (get(db, "unfinished") == "true") get(db, "generation") else null

    private fun enqueue(db: SQLiteDatabase, path: Path, volume: String) {
        db.insertWithOnConflict("pending", null, ContentValues().apply {
            put("path", path.toString())
            put("volume", volume)
        }, SQLiteDatabase.CONFLICT_IGNORE)
    }

    private fun excludedFolders(db: SQLiteDatabase): Set<String> =
        get(db, "excluded").orEmpty().split(NEWLINE).filter { it.isNotEmpty() }.toSet()

    private fun isExcluded(path: String) =
        excludedPaths.any { path == it || path.startsWith("$it/") }

    private fun likeEscape(value: String) =
        value.replace("!", "!!").replace("%", "!%").replace("_", "!_")

    private fun checkRunning() {
        if (stopping.get() || !storage.granted()) throw InterruptedScan()
    }

    private fun get(db: SQLiteDatabase, key: String): String? =
        db.rawQuery("SELECT value FROM meta WHERE key=?", arrayOf(key)).use {
            if (it.moveToFirst()) it.getString(0) else null
        }

    private fun put(db: SQLiteDatabase, key: String, value: String) {
        db.execSQL("INSERT OR REPLACE INTO meta(key,value) VALUES(?,?)", arrayOf(key, value))
    }

    private fun transaction(db: SQLiteDatabase, block: () -> Unit) {
        db.beginTransactionNonExclusive()
        try {
            block()
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    private class InterruptedScan : Exception()

    companion object {
        private const val NEWLINE = "\n"

        /** The same name as `BinFiles.folderName` in Dart. */
        private const val BIN_FOLDER = ".porta-bin"
        private const val BATCH_SIZE = 256
        private const val PAGE_SIZE = 60
        private const val MAX_PAGE_SIZE = 500
        private const val MAX_SAME_SIZE = 4000
        private const val MAX_FOLDERS = 100
        // The same as `imageExtensions` in `image_item.dart`.
        private val images = setOf("jpg", "jpeg", "png", "gif", "webp", "bmp", "svg", "svgz", "heic", "heif", "avif",
            "tiff", "tif", "ico", "cur", "wbmp", "tga", "pbm", "pgm", "ppm", "pnm", "qoi", "pcx", "exr", "psd", "psb",
            "kra", "ora", "icns", "dng", "cr2", "cr3", "nef", "nrw", "arw", "sr2", "orf", "rw2", "raf", "pef", "srw")
        private val video = setOf("mp4", "mov", "m4v", "mkv", "avi", "webm", "3gp", "mpeg", "mpg", "ts", "mts", "m2ts", "flv", "wmv", "asf", "ogv")
        private val audio = setOf("wav", "mp3", "aac", "ogg", "oga", "opus", "flac", "m4a", "m4b", "wma", "aiff", "aif", "aifc", "amr", "3ga", "mid", "midi", "mka", "wv", "ape")
        private val documents = setOf("pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "rtf", "csv",
            "json", "xml", "html", "htm", "xhtml", "odt", "ods", "odp", "log", "dart", "py", "java", "kt", "css", "js",
            "tsv", "tab", "xlsm", "xlsb", "docm", "dotx", "pptm", "pps", "ppsx", "markdown", "text", "jsonl", "yaml", "yml",
            "toml", "ini", "conf", "cfg", "properties", "sql", "sh", "c", "h", "cpp", "go", "rs", "swift",
            "php", "lua", "r", "pl", "ps1", "gradle", "diff", "patch", "tex", "scss", "vue", "scala", "vcf", "ics",
            "epub", "mobi", "azw", "azw3", "fb2", "mhtml", "mht", "xps", "oxps", "djvu", "chm")
        @Volatile private var instance: DeviceIndex? = null

        fun get(context: Context): DeviceIndex =
            instance ?: synchronized(this) { instance ?: DeviceIndex(context).also { instance = it } }

        /** A picture or a video, by its extension. */
        fun isMedia(name: String): Boolean {
            val extension = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
            return extension in images || extension in video
        }

        private fun fold(value: String) = value.lowercase(Locale.ROOT)
        private fun category(extension: String) = when (extension) {
            in images -> "images"
            in video -> "videos"
            in audio -> "audio"
            in documents -> "documents"
            else -> "other"
        }
    }
}
