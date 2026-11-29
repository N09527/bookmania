package yokai.core.sync

import java.io.InputStream
import java.security.MessageDigest
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

/**
 * Reading progress shared with Readify through its own sync file, `sync_state.json` (docs/extensions-and-sync/readify.md).
 * The iOS version (BookmaniaCore/Sync/Readify.swift) does the same; both test suites read the files under
 * core/sync/src/test/resources/fixtures/readify.
 */
object Readify {
    const val STATE_FILE = "sync_state.json"
    const val SCHEMA = 1

    /** The formats both apps read. */
    val FORMATS = setOf("epub", "mobi", "azw3", "cbz", "zip")

    /**
     * Readify's contentHash of a file of [length] bytes (AppRepository.computeFastFingerprint): SHA-256 of the length
     * in decimal, the first 64 KiB and the last 64 KiB at most, in hexadecimal, its first 24 characters.
     */
    fun fingerprint(length: Long, open: () -> InputStream): String {
        val md = MessageDigest.getInstance("SHA-256")
        md.update(length.toString().toByteArray(Charsets.UTF_8))
        val chunk = 64 * 1024
        open().use { input ->
            val head = readUpTo(input, min(chunk.toLong(), length).toInt())
            md.update(head)
            if (length > chunk) {
                val tail = min(chunk.toLong(), length - chunk).toInt()
                skipFully(input, length - tail - head.size)
                md.update(readUpTo(input, tail))
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }.take(24)
    }

    private fun readUpTo(input: InputStream, size: Int): ByteArray {
        val buffer = ByteArray(size)
        var read = 0
        while (read < size) {
            val n = input.read(buffer, read, size - read)
            if (n < 0) break
            read += n
        }
        return if (read == size) buffer else buffer.copyOf(read)
    }

    private fun skipFully(input: InputStream, count: Long) {
        var left = count
        val scrap = ByteArray(8192)
        while (left > 0) {
            val skipped = input.skip(left)
            if (skipped > 0) {
                left -= skipped
                continue
            }
            val n = input.read(scrap, 0, min(scrap.size.toLong(), left).toInt())
            if (n < 0) return
            left -= n
        }
    }
}

/** A book of Readify's sync file: the fields the progress exchange reads (Readify's names and defaults). */
data class ReadifyRecord(
    /** Its place in the file's `books`. */
    val index: Int,
    val id: String,
    val format: String,
    val contentType: String,
    val sourceFileName: String,
    val fileSizeBytes: Long,
    val contentHash: String,
    val lastChapterIndex: Int,
    val lastCharOffset: Int,
    val lastPageIndex: Int,
    val lastReadTime: Long,
    val readingProgress: Double,
    val isRead: Boolean,
    val hasStartedReading: Boolean,
)

/**
 * Readify's `sync_state.json` as read, written back with only some fields of some books changed: everything else,
 * fields Bookmania does not know included, stays as it was.
 */
class ReadifyState private constructor(private val root: JsonObject, val records: List<ReadifyRecord>) {
    companion object {
        fun parse(bytes: ByteArray): ReadifyState {
            val root = try {
                Json.parseToJsonElement(bytes.decodeToString()) as? JsonObject
            } catch (e: Exception) {
                null
            } ?: throw SyncException(SyncException.Kind.Format, "${Readify.STATE_FILE} is not a JSON object")
            val schema = (root["schemaVersion"] as? JsonPrimitive)?.let { it.intOrNull ?: it.content.toIntOrNull() }
            if (schema != Readify.SCHEMA) {
                throw SyncException(SyncException.Kind.Format, "${Readify.STATE_FILE} has schemaVersion $schema, not ${Readify.SCHEMA}")
            }
            val books = root["books"] as? JsonArray ?: JsonArray(emptyList())
            val records = books.mapIndexedNotNull { i, element ->
                val o = element as? JsonObject ?: return@mapIndexedNotNull null
                val id = o.text("id").trim()
                if (id.isEmpty()) return@mapIndexedNotNull null
                val format = o.text("format", "TXT")
                ReadifyRecord(
                    index = i,
                    id = id,
                    format = format,
                    contentType = o.text("contentType", "TEXT"),
                    sourceFileName = o.text("sourceFileName"),
                    fileSizeBytes = o.long("fileSizeBytes", 0),
                    contentHash = o.text("contentHash"),
                    lastChapterIndex = o.long("lastChapterIndex", 0).toInt().coerceAtLeast(0),
                    lastCharOffset = o.long("lastCharOffset", 0).toInt().coerceAtLeast(0),
                    lastPageIndex = o.long("lastPageIndex", 0).toInt().coerceAtLeast(0),
                    lastReadTime = o.long("lastReadTime", 0),
                    readingProgress = o.double("readingProgress", 0.0).coerceIn(0.0, 1.0),
                    isRead = o.bool("isRead", false),
                    hasStartedReading = o.bool("hasStartedReading", false),
                )
            }
            return ReadifyState(root, records)
        }

        private fun JsonObject.primitive(key: String) = this[key] as? JsonPrimitive

        private fun JsonObject.text(key: String, default: String = "") =
            primitive(key)?.takeIf { it !is JsonNull }?.content ?: default

        private fun JsonObject.long(key: String, default: Long) =
            primitive(key)?.let { it.longOrNull ?: it.doubleOrNull?.toLong() ?: it.content.toLongOrNull() } ?: default

        private fun JsonObject.double(key: String, default: Double) =
            primitive(key)?.let { it.doubleOrNull ?: it.content.toDoubleOrNull() } ?: default

        private fun JsonObject.bool(key: String, default: Boolean) =
            primitive(key)?.let { it.booleanOrNull ?: it.content.toBooleanStrictOrNull() } ?: default
    }

    /**
     * The file with [patches] (book index → fields to set) applied and `updatedAtMs` set to [now]. Fields keep their
     * places; a field a book did not have is added at its end.
     */
    fun write(patches: Map<Int, Map<String, JsonPrimitive>>, now: Long): ByteArray {
        val books = root["books"] as? JsonArray ?: JsonArray(emptyList())
        val patchedBooks = JsonArray(
            books.mapIndexed { i, element ->
                val patch = patches[i]
                val o = element as? JsonObject
                if (patch == null || o == null) element else JsonObject(LinkedHashMap<String, JsonElement>(o).apply { putAll(patch) })
            },
        )
        val out = LinkedHashMap<String, JsonElement>(root)
        out["books"] = patchedBooks
        out["updatedAtMs"] = JsonPrimitive(now)
        return Json.encodeToString(JsonElement.serializer(), JsonObject(out)).toByteArray(Charsets.UTF_8)
    }
}

/** A text book's spine (document paths) and the non-whitespace characters of each document (BookStats.charCounts). */
data class ReadifyText(val hrefs: List<String>, val counts: List<Int>)

/** A position as Readify keeps it: its chapter (of the documents with text) and character, and the whole-book fraction. */
data class ReadifyPosition(val chapterIndex: Int, val charOffset: Int, val progress: Double)

/**
 * Text positions between Readify and Bookmania's locator (EbookLocator, backups' field 20101), approximately:
 * Readify's chapters are the spine documents with text, its offsets count every character and its fraction is
 * weighted by characters; Bookmania counts characters without whitespace (readify.md section 2.4).
 */
object ReadifyPositions {
    /**
     * Bookmania's locator (JSON) for Readify's position: with [chapterIndex] (EPUB) the chapter is Readify's and the
     * place in it the nearer of what [progress] and [charOffset] say (both run a little ahead); without it (MOBI,
     * AZW3) only [progress]. Null for a book without text.
     */
    fun locator(text: ReadifyText, chapterIndex: Int?, charOffset: Int, progress: Double, chapterPage: Int?, updatedAt: Long): String? {
        val counts = text.counts
        val sum = counts.sum()
        if (sum <= 0) return null
        val spines = counts.indices.filter { counts[it] > 0 }
        val target = progress.coerceIn(0.0, 1.0) * sum
        var spine = spines.last()
        var within = 1.0
        var before = 0
        for (i in counts.indices) {
            if (counts[i] > 0 && before + counts[i] > target) {
                spine = i
                within = (target - before) / counts[i]
                break
            }
            before += counts[i]
        }
        val chapterSpine = chapterIndex?.let { spines.getOrNull(it) }
        if (chapterSpine != null) {
            if (chapterSpine != spine) {
                within = if (chapterSpine > spine) 0.0 else 1.0
                spine = chapterSpine
            }
            within = min(within, charOffset.toDouble() / counts[spine])
        }
        within = within.coerceIn(0.0, 1.0)
        val total = ((counts.take(spine).sum() + within * counts[spine]) / sum).coerceIn(0.0, 1.0)
        return Json.encodeToString(
            JsonElement.serializer(),
            buildJsonObject {
                put("spine", spine)
                put("href", text.hrefs.getOrElse(spine) { "" })
                put("progression", within)
                put("total", total)
                if (chapterPage != null) put("chapterPage", chapterPage)
                put("updatedAt", updatedAt)
                put("version", 1)
            },
        )
    }

    /**
     * Readify's position for Bookmania's [locator]: the chapter of its document (the next one with text when it has
     * none), the character in it, and the whole-book fraction. Null for a locator that cannot be read.
     */
    fun readify(text: ReadifyText, locator: String): ReadifyPosition? {
        val o = try {
            Json.parseToJsonElement(locator).jsonObject
        } catch (e: Exception) {
            return null
        }
        val counts = text.counts
        val sum = counts.sum()
        if (sum <= 0 || counts.isEmpty()) return null
        var spine = (o["spine"] as? JsonPrimitive)?.intOrNull ?: return null
        val href = (o["href"] as? JsonPrimitive)?.content
        if (href != null && text.hrefs.getOrNull(spine) != href) {
            text.hrefs.indexOf(href).takeIf { it >= 0 }?.let { spine = it }
        }
        spine = spine.coerceIn(0, counts.lastIndex)
        val progression = ((o["progression"] as? JsonPrimitive)?.doubleOrNull ?: 0.0).coerceIn(0.0, 1.0)
        val total = (o["total"] as? JsonPrimitive)?.doubleOrNull
        val spines = counts.indices.filter { counts[it] > 0 }
        var chapter = spines.indexOfFirst { it >= spine }
        val offset = when {
            chapter < 0 -> {
                chapter = spines.lastIndex
                counts[spines.last()]
            }
            spines[chapter] == spine -> (progression * counts[spine]).roundToInt()
            else -> 0
        }
        val progress = total ?: ((counts.take(spine).sum() + progression * counts[spine]) / sum)
        return ReadifyPosition(chapter, offset, progress.coerceIn(0.0, 1.0))
    }
}

/** A text book's structure, for the positions; null when the file cannot be read as one. */
fun interface ReadifyBooks {
    fun text(work: String, path: String): ReadifyText?
}

/** What a pair of a Readify book and a chapter last agreed on (readify.md section 2.3). */
@Serializable
data class ReadifyPair(
    /** Chapter key. */
    val chapter: String,
    val readifyTime: Long,
    /** The chapter's progress as compared ([ReadifyBridge.signature]). */
    val local: String,
    val localRead: Long,
)

@Serializable
data class ReadifyBaseline(
    /** Readify book id → pair. */
    val pairs: Map<String, ReadifyPair> = emptyMap(),
    /** "folder/path|size" → contentHash. */
    val fingerprints: Map<String, String> = emptyMap(),
)

interface ReadifyBaselineStore {
    fun load(): ReadifyBaseline
    fun save(baseline: ReadifyBaseline)
}

data class ReadifyResult(
    /** Readify's file was there. */
    val found: Boolean,
    /** Chapters paired with a Readify book. */
    val matched: Int = 0,
    /** Chapters that took Readify's progress, and Readify books that took Bookmania's (chapter keys). */
    val toBookmania: List<String> = emptyList(),
    val toReadify: List<String> = emptyList(),
)

/**
 * The exchange of readify.md section 2: one run reads Readify's file, pairs its books with the local source's files of
 * [works] (work keys), writes the newer progress each way (Readify first) and keeps what the pairs agreed on.
 * Calls must not run at the same time.
 */
class ReadifyBridge(
    private val dav: WebDavClient,
    /** The Readify folder below the server address, as segments. */
    private val folder: List<String>,
    private val adapter: SyncAdapter,
    private val files: SyncFileAccess,
    private val books: ReadifyBooks,
    private val store: ReadifyBaselineStore,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private enum class Kind { COMIC, EPUB, PERCENT }

    private class LocalFile(val work: String, val folder: String, val path: String, val size: Long) {
        val chapter get() = "$folder/$path"
        val name get() = path.substringAfterLast('/')
        val ext get() = name.substringAfterLast('.', "").lowercase()
        val cacheKey get() = "$chapter|$size"
    }

    fun sync(works: Collection<String>): ReadifyResult {
        repeat(ATTEMPTS) {
            attempt(works)?.let { return it }
        }
        throw SyncException(SyncException.Kind.Http, "${Readify.STATE_FILE} kept changing while it was written", 412)
    }

    /** One run; null when Readify's file changed before it could be written (412). */
    private fun attempt(works: Collection<String>): ReadifyResult? {
        val path = folder + Readify.STATE_FILE
        val (bytes, etag) = dav.getTagged(path) ?: return ReadifyResult(found = false)
        val state = ReadifyState.parse(bytes)
        val baseline = store.load()
        val now = clock()

        val folders = works.filter { it.startsWith(LOCAL_PREFIX) }.associateBy { it.removePrefix(LOCAL_PREFIX) }
        val locals = files.list(folders.keys)
            .mapNotNull { item -> folders[item.work]?.let { LocalFile(it, item.work, item.path, item.size) } }
            .filter { it.ext in Readify.FORMATS }
        val bySize = locals.groupBy { it.size }
        val fingerprints = baseline.fingerprints.toMutableMap()
        fun fingerprint(file: LocalFile): String? = fingerprints[file.cacheKey]
            ?: runCatching { Readify.fingerprint(file.size) { files.open(file.folder, file.path) } }.getOrNull()
                ?.also { fingerprints[file.cacheKey] = it }

        // Pairs: by the fingerprint, else by name and size; the latest of Readify's duplicates first.
        val taken = mutableSetOf<String>()
        val pairs = mutableListOf<Pair<ReadifyRecord, LocalFile>>()
        for (record in state.records.sortedByDescending { it.lastReadTime }) {
            if (record.contentType == "PDF" || record.fileSizeBytes <= 0) continue
            val candidates = bySize[record.fileSizeBytes].orEmpty().filter { it.chapter !in taken }
            if (candidates.isEmpty()) continue
            val match = record.contentHash.takeIf { it.isNotBlank() }?.let { hash -> candidates.firstOrNull { fingerprint(it) == hash } }
                ?: candidates.firstOrNull { record.sourceFileName.isNotBlank() && it.name.equals(record.sourceFileName, ignoreCase = true) }
                ?: continue
            taken += match.chapter
            pairs += record to match
        }

        val snapshots = mutableMapOf<String, ProgressSnapshot>()
        fun snapshot(work: String) = snapshots.getOrPut(work) { adapter.progressSnapshot(work) }
        val patches = mutableMapOf<Int, Map<String, JsonPrimitive>>()
        val localChanges = mutableMapOf<String, MutableMap<String, ChapterChange>>()
        val toBookmania = mutableListOf<String>()
        val toReadify = mutableListOf<String>()
        val kept = mutableListOf<Pair<ReadifyRecord, LocalFile>>()
        for ((record, file) in pairs) {
            val kind = kind(record, file) ?: continue
            // A chapter with no progress here yet (iOS lists only chapters with a state) counts as unread.
            val local = snapshot(file.work).chapters[file.chapter] ?: ChapterValue()
            kept += record to file
            val base = baseline.pairs[record.id]?.takeIf { it.chapter == file.chapter }
            when (direction(record, local, base, now)) {
                Direction.TO_BOOKMANIA -> {
                    localChanges.getOrPut(file.work) { mutableMapOf() }[file.chapter] = toBookmania(record, file, kind, local)
                    toBookmania += file.chapter
                }
                Direction.TO_READIFY -> {
                    patches[record.index] = toReadify(record, file, kind, local)
                    toReadify += file.chapter
                }
                Direction.NONE -> Unit
            }
        }

        // Readify first: when its file changed meanwhile, nothing was done here and the run starts again.
        if (patches.isNotEmpty()) {
            val body = HttpBody.bytes("application/json; charset=utf-8", state.write(patches, now))
            if (!dav.putIfMatch(path, body, etag?.takeUnless { it.startsWith("W/") })) return null
        }
        for ((work, chapters) in localChanges) {
            adapter.applyProgress(work, ProgressChanges(chapters))
            snapshots.remove(work)
        }

        val agreed = baseline.pairs.toMutableMap()
        for ((record, file) in kept) {
            val local = snapshot(file.work).chapters[file.chapter] ?: continue
            val readifyTime = (patches[record.index]?.get("lastReadTime") as? JsonPrimitive)?.longOrNull ?: record.lastReadTime
            agreed[record.id] = ReadifyPair(file.chapter, readifyTime, signature(local), local.lastRead)
        }
        store.save(ReadifyBaseline(agreed, fingerprints))
        return ReadifyResult(found = true, matched = kept.size, toBookmania = toBookmania, toReadify = toReadify)
    }

    private enum class Direction { TO_BOOKMANIA, TO_READIFY, NONE }

    private fun direction(record: ReadifyRecord, local: ChapterValue, base: ReadifyPair?, now: Long): Direction {
        fun newer(readify: Long, bookmania: Long) = when {
            readify > bookmania -> Direction.TO_BOOKMANIA
            bookmania > readify -> Direction.TO_READIFY
            else -> Direction.NONE
        }
        if (base == null) {
            // First pairing. A book Readify never opened says nothing (its time is when it was added there).
            if (!record.isRead && !record.hasStartedReading) return if (started(local)) Direction.TO_READIFY else Direction.NONE
            return newer(record.lastReadTime, local.lastRead)
        }
        val readifyChanged = record.lastReadTime != base.readifyTime
        val localChanged = signature(local) != base.local
        return when {
            readifyChanged && !localChanged -> Direction.TO_BOOKMANIA
            !readifyChanged && localChanged -> Direction.TO_READIFY
            readifyChanged && localChanged -> newer(record.lastReadTime, if (local.lastRead != base.localRead) local.lastRead else now)
            else -> Direction.NONE
        }
    }

    private fun kind(record: ReadifyRecord, file: LocalFile): Kind? = when {
        record.contentType == "PDF" -> null
        record.contentType == "COMIC" || file.ext == "cbz" || file.ext == "zip" -> Kind.COMIC
        file.ext == "epub" -> Kind.EPUB
        file.ext == "mobi" || file.ext == "azw3" -> Kind.PERCENT
        else -> null
    }

    private fun toBookmania(record: ReadifyRecord, file: LocalFile, kind: Kind, local: ChapterValue): ChapterChange {
        if (!record.isRead && !record.hasStartedReading) {
            // Marked as unread in Readify.
            return ChapterChange(progress = ProgressChange(false, 0, 0), position = if (local.locator != null) PositionChange(null) else null)
        }
        val history = if (record.lastReadTime > local.lastRead) HistoryPart(record.lastReadTime, local.duration) else null
        return when (kind) {
            Kind.COMIC -> {
                val pages = pages(local)
                val page = if (pages != null) record.lastPageIndex.coerceAtMost(pages - 1) else record.lastPageIndex
                val left = if (pages != null) pages - page else 0
                ChapterChange(progress = ProgressChange(record.isRead, page, left), history = history)
            }
            Kind.EPUB, Kind.PERCENT -> {
                val locator = books.text(file.folder, file.path)?.let {
                    ReadifyPositions.locator(
                        it,
                        chapterIndex = if (kind == Kind.EPUB) record.lastChapterIndex else null,
                        charOffset = record.lastCharOffset,
                        progress = record.readingProgress,
                        chapterPage = local.page,
                        updatedAt = record.lastReadTime,
                    )
                }
                ChapterChange(
                    progress = ProgressChange(record.isRead, local.page, local.left),
                    position = locator?.let { PositionChange(it) },
                    history = history,
                )
            }
        }
    }

    private fun toReadify(record: ReadifyRecord, file: LocalFile, kind: Kind, local: ChapterValue): Map<String, JsonPrimitive> {
        val time = maxOf(local.lastRead, record.lastReadTime + 1)
        if (!started(local)) {
            // Marked as unread here: as Readify marks a book unread.
            return mapOf(
                "isRead" to JsonPrimitive(false), "hasStartedReading" to JsonPrimitive(false),
                "readingProgress" to JsonPrimitive(0.0), "lastChapterIndex" to JsonPrimitive(0),
                "lastCharOffset" to JsonPrimitive(0), "lastPageIndex" to JsonPrimitive(0), "lastReadTime" to JsonPrimitive(time),
            )
        }
        val out = linkedMapOf<String, JsonPrimitive>(
            "isRead" to JsonPrimitive(local.read),
            "hasStartedReading" to JsonPrimitive(true),
        )
        var progress: Double? = null
        when (kind) {
            Kind.COMIC -> {
                out["lastPageIndex"] = JsonPrimitive(local.page)
                pages(local)?.let { progress = min(1.0, (local.page + 1.0) / it) }
            }
            Kind.EPUB, Kind.PERCENT -> {
                val position = local.locator?.let { locator -> books.text(file.folder, file.path)?.let { ReadifyPositions.readify(it, locator) } }
                if (position != null) {
                    if (kind == Kind.EPUB) {
                        out["lastChapterIndex"] = JsonPrimitive(position.chapterIndex)
                        out["lastCharOffset"] = JsonPrimitive(position.charOffset)
                    }
                    progress = position.progress
                }
            }
        }
        if (local.read) progress = 1.0
        progress?.let { out["readingProgress"] = JsonPrimitive(it) }
        out["lastReadTime"] = JsonPrimitive(time)
        return out
    }

    companion object {
        private const val ATTEMPTS = 3
        private const val LOCAL_PREFIX = "0:"

        /** The chapter's progress as the pairs compare it. */
        fun signature(local: ChapterValue) = "${local.read}|${local.page}|${local.left}|${local.locator.orEmpty()}"

        private fun started(local: ChapterValue) = local.read || local.page > 0 || local.locator != null || local.lastRead > 0

        /**
         * A comic's pages, when the chapter has a page or pages left: the reader keeps the pages left as the pages less
         * the page's index (ReaderViewModel: 1 on the last page).
         */
        private fun pages(local: ChapterValue) = if (local.page > 0 || local.left > 0) local.page + local.left else null
    }
}
