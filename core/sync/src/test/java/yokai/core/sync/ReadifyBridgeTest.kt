package yokai.core.sync

import java.io.ByteArrayInputStream
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class ReadifyBridgeTest {
    private fun fixture(name: String) = javaClass.getResourceAsStream("/fixtures/readify/$name")!!.readBytes()

    /** Byte i is (i * 31 + 7) % 256, as in fingerprints.json. */
    private fun pattern(n: Int) = ByteArray(n) { ((it * 31 + 7) % 256).toByte() }

    // region Readify's file

    @Test
    fun `the fingerprint is Readify's`() {
        val cases = Json.parseToJsonElement(fixture("fingerprints.json").decodeToString()).jsonObject["cases"]!!.jsonArray
        assertEquals(7, cases.size)
        for (case in cases) {
            val length = case.jsonObject["length"]!!.jsonPrimitive.int
            val bytes = pattern(length)
            assertEquals(case.jsonObject["hash"]!!.jsonPrimitive.content, Readify.fingerprint(length.toLong()) { ByteArrayInputStream(bytes) }, "length $length")
        }
    }

    @Test
    fun `the fingerprint reads past a stream that skips little`() {
        val bytes = pattern(200_000)
        val stingy = object : java.io.InputStream() {
            private val inner = ByteArrayInputStream(bytes)
            override fun read() = inner.read()
            override fun read(b: ByteArray, off: Int, len: Int) = inner.read(b, off, minOf(len, 1000))
            override fun skip(n: Long) = 0L
        }
        assertEquals("9cd42e1c4bb0f6866b2fd78c", Readify.fingerprint(200_000) { stingy })
    }

    @Test
    fun `the records are read with Readify's names and defaults`() {
        val state = ReadifyState.parse(fixture("sync_state.json"))
        assertEquals(5, state.records.size)
        val a = state.records[0]
        assertEquals("1f0e6a3c-58a4-4e0e-9a51-1b7d1a8f0a01", a.id)
        assertEquals("EPUB", a.format)
        assertEquals("TEXT", a.contentType)
        assertEquals(70000, a.fileSizeBytes)
        assertEquals("52cb6e33e3bb6b62ff5b4b6f", a.contentHash)
        assertEquals(1, a.lastChapterIndex)
        assertEquals(500, a.lastCharOffset)
        assertEquals(1764300000000, a.lastReadTime)
        assertEquals(0.4, a.readingProgress, 1e-9)
        assertTrue(a.hasStartedReading)
        assertFalse(a.isRead)
        val comic = state.records[1]
        assertEquals("COMIC", comic.contentType)
        assertEquals(3, comic.lastPageIndex)
        assertEquals("", comic.contentHash)
    }

    @Test
    fun `a file Readify would not write is refused`() {
        assertThrows<SyncException> { ReadifyState.parse("[1, 2]".toByteArray()) }
        assertThrows<SyncException> { ReadifyState.parse("not json".toByteArray()) }
        val e = assertThrows<SyncException> { ReadifyState.parse("""{"schemaVersion": 2, "books": []}""".toByteArray()) }
        assertEquals(SyncException.Kind.Format, e.kind)
    }

    @Test
    fun `writing changes only the fields given and keeps everything else`() {
        val original = Json.parseToJsonElement(fixture("sync_state.json").decodeToString()).jsonObject
        val state = ReadifyState.parse(fixture("sync_state.json"))
        val written = Json.parseToJsonElement(
            state.write(mapOf(1 to mapOf("lastPageIndex" to JsonPrimitive(7), "newField" to JsonPrimitive("x"))), now = 1764500000000).decodeToString(),
        ).jsonObject
        assertEquals(1764500000000, written["updatedAtMs"]!!.jsonPrimitive.long)
        for (key in original.keys - "updatedAtMs" - "books") assertEquals(original[key], written[key], key)
        val before = original["books"]!!.jsonArray
        val after = written["books"]!!.jsonArray
        assertEquals(before.size, after.size)
        for (i in before.indices) if (i != 1) assertEquals(before[i], after[i], "book $i")
        val comic = after[1].jsonObject
        assertEquals(7, comic["lastPageIndex"]!!.jsonPrimitive.int)
        assertEquals("x", comic["newField"]!!.jsonPrimitive.content)
        assertEquals(before[1].jsonObject.keys.toList() + "newField", comic.keys.toList())
        for (key in before[1].jsonObject.keys - "lastPageIndex") assertEquals(before[1].jsonObject[key], comic[key], key)
        assertEquals(JsonObject(mapOf("kept" to JsonPrimitive(true))), after[0].jsonObject["laterField"])
        assertEquals(JsonArray(listOf(JsonPrimitive(1), JsonPrimitive(2), JsonPrimitive(3))), written["laterTopLevel"])
    }

    // endregion

    // region Positions

    /** A cover without text, three chapters, a picture page: Readify's chapters are spines 1, 2 and 4. */
    private val text = ReadifyText(listOf("cover.xhtml", "c1.xhtml", "c2.xhtml", "pic.xhtml", "c3.xhtml"), listOf(0, 1000, 2000, 0, 1000))

    private fun locator(json: String) = Json.parseToJsonElement(json).jsonObject

    @Test
    fun `Readify's chapter is kept and the place in it is the nearer estimate`() {
        // Chapter 1 (spine 2): the fraction says 30 % into it, the offset 25 %.
        val l = locator(ReadifyPositions.locator(text, chapterIndex = 1, charOffset = 500, progress = 0.4, chapterPage = 12, updatedAt = 5)!!)
        assertEquals(2, l["spine"]!!.jsonPrimitive.int)
        assertEquals("c2.xhtml", l["href"]!!.jsonPrimitive.content)
        assertEquals(0.25, l["progression"]!!.jsonPrimitive.double, 1e-9)
        assertEquals(0.375, l["total"]!!.jsonPrimitive.double, 1e-9)
        assertEquals(12, l["chapterPage"]!!.jsonPrimitive.int)
        assertEquals(5, l["updatedAt"]!!.jsonPrimitive.long)
        // A fraction pointing into another chapter: the chapter's start (or, earlier, its end bounded by the offset).
        assertEquals(0.0, locator(ReadifyPositions.locator(text, 2, 900, 0.1, null, 0)!!)["progression"]!!.jsonPrimitive.double, 1e-9)
        val later = locator(ReadifyPositions.locator(text, 0, 900, 0.9, null, 0)!!)
        assertEquals(1, later["spine"]!!.jsonPrimitive.int)
        assertEquals(0.9, later["progression"]!!.jsonPrimitive.double, 1e-9)
        assertNull(later["chapterPage"])
        // At the start of a chapter.
        assertEquals(0.0, locator(ReadifyPositions.locator(text, 1, 0, 0.3, null, 0)!!)["progression"]!!.jsonPrimitive.double, 1e-9)
    }

    @Test
    fun `without a chapter only the fraction counts`() {
        val l = locator(ReadifyPositions.locator(text, chapterIndex = null, charOffset = 0, progress = 0.9, chapterPage = null, updatedAt = 0)!!)
        assertEquals(4, l["spine"]!!.jsonPrimitive.int)
        assertEquals(0.6, l["progression"]!!.jsonPrimitive.double, 1e-9)
        val end = locator(ReadifyPositions.locator(text, null, 0, 1.0, null, 0)!!)
        assertEquals(4, end["spine"]!!.jsonPrimitive.int)
        assertEquals(1.0, end["progression"]!!.jsonPrimitive.double, 1e-9)
        // A chapter Readify has but this count does not: the fraction decides.
        assertEquals(4, locator(ReadifyPositions.locator(text, 9, 10, 0.9, null, 0)!!)["spine"]!!.jsonPrimitive.int)
        assertNull(ReadifyPositions.locator(ReadifyText(listOf("a"), listOf(0)), 0, 0, 0.5, null, 0))
    }

    @Test
    fun `Bookmania's position becomes Readify's chapter, character and fraction`() {
        val p = ReadifyPositions.readify(text, """{"spine":2,"href":"c2.xhtml","progression":0.25,"total":0.375}""")!!
        assertEquals(ReadifyPosition(1, 500, 0.375), p)
        // Without a total, from the counts.
        assertEquals(0.375, ReadifyPositions.readify(text, """{"spine":2,"href":"c2.xhtml","progression":0.25}""")!!.progress, 1e-9)
        // A picture page: the next chapter's start; past the last: the end of the last.
        assertEquals(ReadifyPosition(2, 0, 0.75), ReadifyPositions.readify(text, """{"spine":3,"href":"pic.xhtml","pageProgression":0.5}""")!!)
        // The path wins over a spine index that moved.
        assertEquals(0, ReadifyPositions.readify(text, """{"spine":2,"href":"c1.xhtml","progression":0.5}""")!!.chapterIndex)
        assertNull(ReadifyPositions.readify(text, "{"))
        assertNull(ReadifyPositions.readify(text, """{"href":"c1.xhtml"}"""))
    }

    // endregion

    // region The exchange

    private class Store : ReadifyBaselineStore {
        var baseline = ReadifyBaseline()
        override fun load() = baseline
        override fun save(baseline: ReadifyBaseline) {
            this.baseline = baseline
        }
    }

    private val epub = "Work A/Book A.epub"
    private val comic = "Comics/Vol 1.cbz"
    private val workA = "0:Work A"
    private val comics = "0:Comics"
    private val statePath = "Readify/sync_state.json"

    private inner class Setup(
        epubValue: ChapterValue = ChapterValue(),
        comicValue: ChapterValue = ChapterValue(),
        stateFile: ByteArray? = fixture("sync_state.json"),
        var now: Long = 1764600000000,
    ) {
        val server = InMemoryWebDav()
        val device = FakeDevice("bookmania")
        val store = Store()
        val bridge: ReadifyBridge

        init {
            server.collections += "Readify"
            stateFile?.let { server.files[statePath] = it }
            device.files[epub] = pattern(70000)
            device.files[comic] = pattern(5000)
            device.files["Work A/cover.jpg"] = pattern(10) // not a book
            device.setChapter(workA, epub, epubValue)
            device.setChapter(comics, comic, comicValue)
            bridge = ReadifyBridge(
                WebDavClient(server.base, "reader", "secret", server),
                listOf("Readify"), device, device, { _, path -> if (path.endsWith(".epub")) text else null }, store,
            ) { now }
        }

        fun sync() = bridge.sync(listOf(workA, comics))

        fun book(i: Int) = Json.parseToJsonElement(server.text(statePath)!!).jsonObject["books"]!!.jsonArray[i].jsonObject
    }

    @Test
    fun `nothing happens without Readify's file`() {
        val s = Setup(stateFile = null)
        assertEquals(ReadifyResult(found = false), s.sync())
        assertTrue(s.server.requests.none { it.startsWith("PUT") })
        assertEquals(ReadifyBaseline(), s.store.baseline)
    }

    @Test
    fun `first pairing - Readify's newer progress comes here, and Bookmania's newer one goes there`() {
        // The EPUB was read in Readify after here; the comic was read here after Readify.
        val s = Setup(
            epubValue = ChapterValue(page = 3, left = 40, lastRead = 1764000000000, duration = 77),
            comicValue = ChapterValue(page = 6, left = 4, lastRead = 1764500000000),
        )
        val result = s.sync()
        assertTrue(result.found)
        assertEquals(2, result.matched)
        assertEquals(listOf(epub), result.toBookmania)
        assertEquals(listOf(comic), result.toReadify)

        val e = s.device.chapter(workA, epub)!!
        assertFalse(e.read)
        assertEquals(3, e.page) // the estimated pages stay
        assertEquals(1764300000000, e.lastRead)
        assertEquals(77, e.duration)
        val l = locator(e.locator!!)
        assertEquals(2, l["spine"]!!.jsonPrimitive.int)
        assertEquals(0.25, l["progression"]!!.jsonPrimitive.double, 1e-9)
        assertEquals(3, l["chapterPage"]!!.jsonPrimitive.int)

        val c = s.book(1)
        assertEquals(6, c["lastPageIndex"]!!.jsonPrimitive.int)
        assertEquals(0.7, c["readingProgress"]!!.jsonPrimitive.double, 1e-9) // page 7 of 10
        assertEquals(1764500000000, c["lastReadTime"]!!.jsonPrimitive.long)
        assertTrue(c["hasStartedReading"]!!.jsonPrimitive.boolean)
        assertFalse(c["isRead"]!!.jsonPrimitive.boolean)
        // The EPUB's record (paired by its fingerprint), the old copy, the TXT and the PDF are as they were.
        val original = Json.parseToJsonElement(fixture("sync_state.json").decodeToString()).jsonObject["books"]!!.jsonArray
        for (i in listOf(0, 2, 3, 4)) assertEquals(original[i], s.book(i), "book $i")
        assertEquals(listOf<String?>("\"${fixture("sync_state.json").contentHashCode()}\""), s.server.ifMatches)

        // Nothing changed since: nothing is written either way.
        val again = s.sync()
        assertEquals(2, again.matched)
        assertEquals(emptyList<String>(), again.toBookmania)
        assertEquals(emptyList<String>(), again.toReadify)
        assertEquals(1, s.server.requests.count { it.startsWith("PUT") })
    }

    @Test
    fun `a book Readify never opened does not clear the progress here`() {
        val state = String(fixture("sync_state.json")).replace(
            "\"readingProgress\": 0.4,\n      \"isRead\": false,\n      \"hasStartedReading\": true\n    },\n    {\n      \"id\": \"3c7a",
            "\"readingProgress\": 0.0,\n      \"isRead\": false,\n      \"hasStartedReading\": false\n    },\n    {\n      \"id\": \"3c7a",
        )
        assertTrue(state != String(fixture("sync_state.json")))
        // Added to Readify (its time: when it was added) long after the comic was read here.
        val s = Setup(comicValue = ChapterValue(page = 2, left = 7, lastRead = 1700000000000), stateFile = state.toByteArray())
        val result = s.sync()
        assertEquals(listOf(comic), result.toReadify)
        assertEquals(2, s.device.chapter(comics, comic)!!.page)
        assertEquals(2, s.book(1)["lastPageIndex"]!!.jsonPrimitive.int)
        assertEquals(1764100000001, s.book(1)["lastReadTime"]!!.jsonPrimitive.long) // just after Readify's time
    }

    @Test
    fun `later changes go the way they were made`() {
        val s = Setup(epubValue = ChapterValue(lastRead = 1764000000000), comicValue = ChapterValue(page = 6, left = 3, lastRead = 1764500000000))
        s.sync()

        // Marked as read here (no new reading time): goes to Readify.
        s.device.setChapter(workA, epub, s.device.chapter(workA, epub)!!.copy(read = true))
        s.now = 1764700000000
        val r1 = s.sync()
        assertEquals(listOf(epub), r1.toReadify)
        val a = s.book(0)
        assertTrue(a["isRead"]!!.jsonPrimitive.boolean)
        assertEquals(1.0, a["readingProgress"]!!.jsonPrimitive.double, 1e-9)
        assertEquals(1764300000001, a["lastReadTime"]!!.jsonPrimitive.long)

        // Marked as unread in Readify: comes here, the position cleared.
        val file = Json.parseToJsonElement(s.server.text(statePath)!!).jsonObject
        val books = file["books"]!!.jsonArray.toMutableList()
        books[0] = JsonObject(
            books[0].jsonObject + mapOf(
                "isRead" to JsonPrimitive(false), "hasStartedReading" to JsonPrimitive(false), "readingProgress" to JsonPrimitive(0.0),
                "lastChapterIndex" to JsonPrimitive(0), "lastCharOffset" to JsonPrimitive(0), "lastReadTime" to JsonPrimitive(1764800000000),
            ),
        )
        s.server.files[statePath] = JsonObject(file + ("books" to JsonArray(books))).toString().toByteArray()
        val r2 = s.sync()
        assertEquals(listOf(epub), r2.toBookmania)
        val e = s.device.chapter(workA, epub)!!
        assertFalse(e.read)
        assertEquals(0, e.page)
        assertNull(e.locator)

        // Both changed: the newer wins (here a reading time later than Readify's).
        s.device.setChapter(comics, comic, s.device.chapter(comics, comic)!!.copy(page = 8, left = 1, lastRead = 1764900000000))
        val file2 = Json.parseToJsonElement(s.server.text(statePath)!!).jsonObject
        val books2 = file2["books"]!!.jsonArray.toMutableList()
        books2[1] = JsonObject(books2[1].jsonObject + mapOf("lastPageIndex" to JsonPrimitive(4), "lastReadTime" to JsonPrimitive(1764850000000)))
        s.server.files[statePath] = JsonObject(file2 + ("books" to JsonArray(books2))).toString().toByteArray()
        val r3 = s.sync()
        assertEquals(listOf(comic), r3.toReadify)
        assertEquals(8, s.book(1)["lastPageIndex"]!!.jsonPrimitive.int)
        assertEquals(1764900000000, s.book(1)["lastReadTime"]!!.jsonPrimitive.long)
    }

    @Test
    fun `when Readify writes in between, the run starts again from its new file`() {
        val s = Setup(comicValue = ChapterValue(page = 6, left = 3, lastRead = 1764500000000))
        var once = true
        s.server.beforePut = { path ->
            if (once && path == statePath) {
                once = false
                // Readify's own sync: the comic read further there, later.
                val file = Json.parseToJsonElement(s.server.text(statePath)!!).jsonObject
                val books = file["books"]!!.jsonArray.toMutableList()
                books[1] = JsonObject(books[1].jsonObject + mapOf("lastPageIndex" to JsonPrimitive(8), "lastReadTime" to JsonPrimitive(1764550000000)))
                s.server.files[statePath] = JsonObject(file + ("books" to JsonArray(books))).toString().toByteArray()
            }
        }
        val result = s.sync()
        // The comic from Readify's new file (and the EPUB, paired for the first time, from Readify too).
        assertEquals(setOf(comic, epub), result.toBookmania.toSet())
        assertEquals(emptyList<String>(), result.toReadify)
        assertEquals(8, s.device.chapter(comics, comic)!!.page)
        assertEquals(1, s.device.chapter(comics, comic)!!.left) // the last of 9 pages: 1 left, as the reader keeps it
        assertEquals(1764550000000, s.device.chapter(comics, comic)!!.lastRead)
        assertEquals(8, s.book(1)["lastPageIndex"]!!.jsonPrimitive.int)
        // One PUT, refused (412); the second run had nothing to write.
        assertEquals(1, s.server.ifMatches.size)
        assertEquals(1, s.server.requests.count { it.startsWith("PUT") })
        assertEquals(2, s.server.requests.count { it == "GET $statePath" })
    }

    @Test
    fun `a server without ETags is written as Readify writes it`() {
        val s = Setup(comicValue = ChapterValue(page = 6, left = 3, lastRead = 1764500000000))
        val bare = object : HttpTransport {
            override fun execute(request: HttpRequest, sink: ((java.io.InputStream) -> Unit)?): HttpResponse {
                val r = s.server.execute(request, sink)
                return HttpResponse(r.status, r.headers - "etag", r.body)
            }
        }
        val bridge = ReadifyBridge(
            WebDavClient(s.server.base, "reader", "secret", bare), listOf("Readify"), s.device, s.device, { _, _ -> null }, s.store,
        ) { s.now }
        assertEquals(listOf(comic), bridge.sync(listOf(workA, comics)).toReadify)
        assertEquals(listOf<String?>(null), s.server.ifMatches)
    }

    @Test
    fun `a PDF or a work left out is not paired`() {
        val s = Setup(comicValue = ChapterValue(page = 6, left = 3, lastRead = 1764500000000))
        // Only Work A: the comic (and the PDF of the same size and fingerprint) stay out.
        val result = s.bridge.sync(listOf(workA))
        assertEquals(1, result.matched)
        assertEquals(setOf("1f0e6a3c-58a4-4e0e-9a51-1b7d1a8f0a01"), s.store.baseline.pairs.keys)
        assertNotNull(s.store.baseline.fingerprints["$epub|70000"])
    }

    // endregion
}
